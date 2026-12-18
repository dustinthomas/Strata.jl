# Compare a CPU composite, layered Strata strokes, and a fragment pass.
include("pass.jl")
using Test

const SKY = rgba(6,13,27)
const ICE = rgba(73,174,255)

function lit_disc(w, h)
    image = Texture2D(w,h)
    for y in 1:h, x in 1:w
        a = ((x-.5f0)/w - .42f0)*2f0/.31f0
        b = ((y-.5f0)/h - .5f0)/.31f0
        r = sqrt(a*a + b*b)
        if r < 1f0
            sun = max(0f0, -.57f0*a - .62f0*b + .54f0*sqrt(max(0f0,1f0-a*a-b*b)))
            glow = .72f0*sun + exp((r-1f0)*28f0)*(.34f0+.52f0*sun)
            color = rgba(round(Int,7+73glow),round(Int,15+174glow),round(Int,34+255glow))
        else
            color = with_alpha(ICE,round(UInt8,255f0*.48f0*exp((1f0-r)*19f0)))
        end
        image.pixels[(y-1)*w+x] = color.argb
    end
    return image
end

function composite!(image, disc, tick)
    w, h = Int(image.width), Int(image.height)
    @assert (image.width,image.height) == (disc.width,disc.height)
    @inbounds for y in 1:h, x in 1:w
        i = (y-1)*w+x
        pixel = disc.pixels[i]
        if pixel >> 24 == 0xff
            image.pixels[i] = pixel
            continue
        end
        d = abs((y-.5f0)/h - (.5f0+tick-.44f0*((x-.5f0)/w-.42f0)))
        glow = .32f0*exp(-d*62f0) + .68f0*max(0f0,1f0-d*265f0)
        route = rgba(round(Int,6+202glow),round(Int,13+177glow),round(Int,27+101glow))
        image.pixels[i] = S._lerp_rgba(route, ICE, Float32(pixel >> 24)/255f0).argb
    end
    texture_mark_dirty!(image)
end

function layers!(list, disc, tick)
    w, h = Float32(disc.width), Float32(disc.height)
    line = Line(0f0, h*(.5f0+tick+.44f0*.42f0), w, h*(.5f0+tick-.44f0*.58f0))
    for (width,alpha) in ((.064f0,12),(.028f0,24),(.012f0,48),(.004f0,208))
        draw!(list,line,Stroke(rgba(225,206,132,alpha),width*h))
    end
    draw!(list,Rect(0f0,0f0,w,h),disc)
end

function orbit_frame!(pass, list, image, disc, trail, tick, mode, changed)
    reset!(list)
    if mode === :cached
        w, h = Float32(disc.width), Float32(disc.height)
        draw!(list,Rect(0f0,round(tick*h),w,h),trail)
        draw!(list,Rect(0f0,0f0,w,h),disc)
    elseif mode === :layers
        layers!(list,disc,tick)
    else
        draw!(list,Rect(0f0,0f0,Float32(image.width),Float32(image.height)),image)
        if changed
            if mode === :gpu
                @assert render_field!(pass,list,image,tick)
            else
                composite!(image,disc,tick)
            end
        end
    end
    execute!(pass.backend,list,SKY)
    gl_finish!(pass.backend)
end

function close_pixels(a, b)
    length(a) == length(b) || return false
    for i in eachindex(a), shift in (0,8,16,24)
        delta = Int((a[i] >> shift) & 255) - Int((b[i] >> shift) & 255)
        abs(delta) <= 2 || return false
    end
    return true
end

function check_motion!(pass,list,image,disc,trail)
    h = Float32(image.height)
    target = UInt32[]
    pixels = UInt32[]
    for tick in (-.15f0, .073f0, .16f0)
        for mode in (:cached, :gpu)
            # The translated trail uses nearest sampling. The shader moves continuously.
            offset = mode === :cached ? round(tick*h)/h : tick
            orbit_frame!(pass,list,image,disc,trail,offset,:cpu,true)
            @test S.gl_read_framebuffer!(pass.backend,target)
            orbit_frame!(pass,list,image,disc,trail,tick,mode,true)
            @test S.gl_read_framebuffer!(pass.backend,pixels)
            @test close_pixels(target,pixels)
            orbit_frame!(pass,list,image,disc,trail,tick,mode,false)
            @test S.gl_read_framebuffer!(pass.backend,pixels)
            @test close_pixels(target,pixels)
        end
    end
end

function measure_orbit!(pass, w, h, out)
    list = DrawList(32)
    start_cache = time_ns()
    disc = lit_disc(w,h)
    trail = Texture2D(w,h)
    composite!(trail,Texture2D(w,h),0f0)
    println("Cache construction (ms) ",(time_ns()-start_cache)/1e6)
    image = Texture2D(w,h)
    reference = UInt32[]
    for mode in (:cpu, :layers, :cached, :gpu)
        for moving in (true,false)
            times = Float64[]
            for i in 1:80
                tick = moving ? .16f0*sinpi(i/40f0) : 0f0
                start = time_ns()
                bytes = @allocated orbit_frame!(pass,list,image,disc,trail,tick,mode,moving)
                elapsed = time_ns()-start
                i <= 20 && continue
                @assert bytes == 0
                push!(times,elapsed/1e6)
            end
            sort!(times)
            println((w,mode,moving,times[30],times[57]))
        end
        pixels = UInt32[]
        @test S.dev_capture_frame_png!(pass.backend,pixels,joinpath(out,"$w-$mode.png"))
        @test first(pixels) == last(pixels) == SKY.argb
        if mode === :cpu
            reference = pixels
        elseif mode !== :layers
            @test length(reference) == length(pixels) == w*h
            @test close_pixels(reference,pixels)
        end
        # The path crosses the planet center, but can never show through it.
        center = (h÷2)*w+round(Int,.42w)
        @test pixels[center] == reference[center]
        # Away from the limb the route should have a bright core.
        x = w÷8
        y = round(Int,h*(.5f0-.44f0*((x-.5f0)/w-.42f0)))
        @test maximum((pixels[row*w+x]>>16)&255 for row in y-2:y+2) > 90
        if mode === :cached || mode === :layers
            fb = Framebuffer(w,h)
            clear!(fb,SKY)
            execute!(fb,list,empty_sdf_atlas())
            @test fb.pixels[center] == reference[center]
            @test maximum((fb.pixels[row*w+x]>>16)&255 for row in y-2:y+2) > 90
            export_png(joinpath(out,"$w-$mode-software.png"),fb)
        end
    end
    check_motion!(pass,list,image,disc,trail)
    # Reuse the destination after the shader, including on a paused frame.
    orbit_frame!(pass,list,image,disc,trail,0f0,:cpu,true)
    fallback = UInt32[]
    @test S.gl_read_framebuffer!(pass.backend,fallback)
    @test isequal(fallback,reference)
end

function resize_orbit!(g, w, h)
    start = time_ns()
    S.@_sdl_ccall(:SDL_SetWindowSize, Cvoid, (Ptr{Cvoid}, Cint, Cint), g.window, w, h)
    gl_resize!(g,Int32(w),Int32(h))
    elapsed = time_ns() - start
    @test (g.drawable_width,g.drawable_height) == (w,h)
    println("Resize to ",w," (ms) ",elapsed/1e6)
end

@testset "Orbit rim and route occlusion" begin
    out = joinpath("build","rim")
    mkpath(out)
    atlas = S._load_app_atlas(AppConfig())
    # SDL offscreen surfaces can keep their original backing allocation on resize.
    # Allocate the largest tested surface before exercising both viewport sizes.
    g = gl_create_backend("Orbit",1024,512,atlas;hidden=true,vsync=false)
    try
        pass = FieldPass(g,shader("rim.frag"))
        @assert pass !== nothing
        try
            resize_orbit!(g,512,256)
            measure_orbit!(pass,512,256,out)
            resize_orbit!(g,1024,512)
            measure_orbit!(pass,1024,512,out)
        finally
            close(pass)
        end
    finally
        gl_destroy!(g)
    end
end
