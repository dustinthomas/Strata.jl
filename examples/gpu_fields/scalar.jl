# Use alongside pass.jl, grid.jl and palette.jl.
using .ScalarFields, .FieldColors

mutable struct ScalarPass
    pass::FieldPass
    colors::UInt32
    table::Vector{UInt32}
    palette::UInt8
    scale::Scale
    palette_loc::Cint
    range_loc::Cint
    missing_loc::Cint
    limit::Int
    get_error::Ptr{Cvoid}
    source::Union{Nothing,GridSnapshot}
    generation::UInt64
    grid_bytes::Int
    palette_bytes::Int
end

function ScalarPass(g::GLBackend; limit = typemax(Int))
    pass = FieldPass(g, shader("scalar.frag"))
    pass === nothing && return nothing
    p = g.procs
    maximum = Ref{Cint}(0)
    ccall(p.glGetIntegerv, Cvoid, (UInt32, Ref{Cint}), 0x0d33, maximum) # GL_MAX_TEXTURE_SIZE
    id = Ref{UInt32}(0)
    ccall(p.glGenTextures, Cvoid, (Cint, Ref{UInt32}), 1, id)
    if id[] == 0 || maximum[] < 1025
        id[] != 0 && ccall(p.glDeleteTextures, Cvoid, (Cint, Ref{UInt32}), 1, id)
        close(pass)
        return nothing
    end
    loc(name) = ccall(p.glGetUniformLocation, Cint, (UInt32, Cstring), pass.prog, name)
    return ScalarPass(pass, id[], zeros(UInt32, 1025), 0, Scale(CMAP_VIRIDIS, 0, 1),
                      loc("colors"), loc("bounds"), loc("missingColor"),
                      min(limit, Int(maximum[])), S._gl_proc("glGetError"), nothing, 0, 0, 0)
end

function Base.close(s::ScalarPass)
    g = s.pass.backend
    if s.colors != 0 && S._gl_is_live(g)
        ccall(g.procs.glDeleteTextures, Cvoid, (Cint, Ref{UInt32}), 1, Ref(s.colors))
    end
    s.colors = 0
    s.source = nothing
    close(s.pass)
end

function bind_inputs!(s::ScalarPass, a::FieldPass)
    p = a.backend.procs
    ccall(p.glActiveTexture, Cvoid, (UInt32,), S.GL_TEXTURE1)
    ccall(p.glBindTexture, Cvoid, (UInt32,UInt32), S.GL_TEXTURE_2D, s.colors)
    ccall(p.glUniform1i, Cvoid, (Cint,Cint), s.palette_loc, 1)
    ccall(p.glUniform2f, Cvoid, (Cint,Float32,Float32), s.range_loc, s.scale.low, s.scale.high)
    c = s.scale.missing_color
    ccall(p.glUniform4f, Cvoid, (Cint,Float32,Float32,Float32,Float32), s.missing_loc,
          color_r(c)/255f0, color_g(c)/255f0, color_b(c)/255f0, color_a(c)/255f0)
end

function upload_palette!(s, palette)
    for i in 0:1024
        s.table[i+1] = colormap_sample(palette, i / 1024f0).argb
    end
    p = s.pass.backend.procs
    ccall(p.glActiveTexture, Cvoid, (UInt32,), S.GL_TEXTURE1)
    ccall(p.glBindTexture, Cvoid, (UInt32,UInt32), S.GL_TEXTURE_2D, s.colors)
    for param in (S.GL_TEXTURE_MIN_FILTER, S.GL_TEXTURE_MAG_FILTER)
        ccall(p.glTexParameteri, Cvoid, (UInt32,UInt32,Cint), S.GL_TEXTURE_2D, param, S.GL_NEAREST)
    end
    ccall(p.glTexImage2D, Cvoid, (UInt32,Cint,Cint,Cint,Cint,Cint,UInt32,UInt32,Ptr{UInt32}),
          S.GL_TEXTURE_2D, 0, S.GL_RGBA8, 1025, 1, 0, S.GL_BGRA, S.GL_UNSIGNED_INT_8_8_8_8_REV, s.table)
    ccall(s.get_error, UInt32, ()) == 0 || return false
    s.palette_bytes += sizeof(s.table)
    s.palette = UInt8(palette)
    return true
end

"""Render into a dedicated image. On false use the CPU image for this frame."""
function scalar!(s::ScalarPass, list::DrawList, dest::Texture2D, grid::GridSnapshot, scale::Scale)
    a = s.pass
    a.prog != 0 && S._gl_is_live(a.backend) || return false
    w, h = size(grid.samples)
    (w,h) == (dest.width,dest.height) && max(w,h) <= s.limit || return false
    color_a(scale.missing_color) == 255 || return false
    if s.source !== grid || s.generation != grid.generation
        s.source = nothing
        publish!(a, grid.samples) || return false
        if ccall(s.get_error, UInt32, ()) != 0
            a.width = a.height = 0
            return false
        end
        s.source, s.generation = grid, grid.generation
        s.grid_bytes += sizeof(grid.samples)
    end
    if s.palette != UInt8(scale.palette)
        s.palette = 0
        upload_palette!(s, scale.palette) || return false
    end
    s.scale = scale
    return render_field!(a, list, dest, 0f0, s) && ccall(s.get_error, UInt32, ()) == 0
end
