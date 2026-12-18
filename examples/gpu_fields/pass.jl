# Experimental adapter for a single current Strata OpenGL context.
# A Texture2D is the portable fallback and identifies the destination in this frame.
using Strata
const S = Strata
shader(file) = S._glsl_es300_to_gl330(replace(read(joinpath(@__DIR__, file), String), "\r\n" => "\n"))
const vert = shader("quad.vert")

function program(procs,fragment)::UInt32
    vs = S._gl_compile_shader_safe(procs, S.GL_VERTEX_SHADER, vert)
    vs == UInt32(0) && return UInt32(0)
    fs = S._gl_compile_shader_safe(procs, S.GL_FRAGMENT_SHADER, fragment)
    if fs == UInt32(0)
        ccall(procs.glDeleteShader, Cvoid, (UInt32,), vs)
        return UInt32(0)
    end
    prog = ccall(procs.glCreateProgram, UInt32, ())
    if prog == UInt32(0)
        ccall(procs.glDeleteShader, Cvoid, (UInt32,), vs)
        ccall(procs.glDeleteShader, Cvoid, (UInt32,), fs)
        return UInt32(0)
    end
    ccall(procs.glAttachShader, Cvoid, (UInt32, UInt32), prog, vs)
    ccall(procs.glAttachShader, Cvoid, (UInt32, UInt32), prog, fs)
    ccall(procs.glLinkProgram, Cvoid, (UInt32,), prog)
    linked = Ref{Cint}(0)
    ccall(procs.glGetProgramiv, Cvoid, (UInt32, UInt32, Ref{Cint}), prog, S.GL_LINK_STATUS, linked)
    ccall(procs.glDeleteShader, Cvoid, (UInt32,), vs)
    ccall(procs.glDeleteShader, Cvoid, (UInt32,), fs)
    if linked[] == Cint(0)
        ccall(procs.glDeleteProgram, Cvoid, (UInt32,), prog)
        return UInt32(0)
    end
    return prog
end

# The adapter owns only the program, geometry, framebuffer and optional scalar
# input. The destination always belongs to the backend. It can change slots.
mutable struct FieldPass
    backend::GLBackend
    prog::UInt32
    vao::UInt32
    fbo::UInt32
    loc::Cint
    needs_grid::Bool
    source::UInt32
    width::Int
    height::Int
end

function FieldPass(g::GLBackend, fragment::String)
    S._gl_is_live(g) || return nothing
    p = g.procs
    prog = program(p, fragment)
    prog == 0 && return nothing
    loc = ccall(p.glGetUniformLocation, Cint, (UInt32, Cstring), prog, "tick")
    field = ccall(p.glGetUniformLocation, Cint, (UInt32, Cstring), prog, "field")
    a = FieldPass(g, prog, S._gl_gen_vao(p), S._gl_gen_fbo(p), loc, field >= 0, 0, 0, 0)
    if a.vao == 0 || a.fbo == 0
        close(a)
        return nothing
    end
    return a
end

function Base.close(a::FieldPass)
    a.prog == 0 && return
    if S._gl_is_live(a.backend)
        p = a.backend.procs
        ccall(p.glDeleteProgram, Cvoid, (UInt32,), a.prog)
        ccall(p.glDeleteFramebuffers, Cvoid, (Cint, Ref{UInt32}), 1, Ref(a.fbo))
        ccall(p.glDeleteVertexArrays, Cvoid, (Cint, Ref{UInt32}), 1, Ref(a.vao))
        ccall(p.glDeleteTextures, Cvoid, (Cint, Ref{UInt32}), 1, Ref(a.source))
    end
    a.prog = 0
    return
end

# Julia's first index is horizontal. Upload only when the solver publishes a grid.
function publish!(a::FieldPass, grid::Matrix{Float32})
    a.prog != 0 && S._gl_is_live(a.backend) && !isempty(grid) || return false
    p = a.backend.procs
    w, h = size(grid)
    ccall(p.glActiveTexture, Cvoid, (UInt32,), S.GL_TEXTURE0)
    if a.source == 0
        ref = Ref{UInt32}(0)
        ccall(p.glGenTextures, Cvoid, (Cint, Ref{UInt32}), 1, ref)
        a.source = ref[]
        a.source == 0 && return false
    end
    ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), S.GL_TEXTURE_2D, a.source)
    if (w,h) != (a.width,a.height)
        for param in (S.GL_TEXTURE_MIN_FILTER, S.GL_TEXTURE_MAG_FILTER)
            ccall(p.glTexParameteri, Cvoid, (UInt32, UInt32, Cint), S.GL_TEXTURE_2D, param, S.GL_NEAREST)
        end
        ccall(p.glTexImage2D, Cvoid,
              (UInt32,Cint,Cint,Cint,Cint,Cint,UInt32,UInt32,Ptr{Float32}),
              S.GL_TEXTURE_2D, 0, 0x822e, w, h, 0, S.GL_RED, S.GL_FLOAT, grid) # R32F
        a.width, a.height = w,h
    else
        ccall(p.glTexSubImage2D, Cvoid,
              (UInt32,Cint,Cint,Cint,Cint,Cint,UInt32,UInt32,Ptr{Float32}),
              S.GL_TEXTURE_2D, 0, 0, 0, w, h, S.GL_RED, S.GL_FLOAT, grid)
    end
    ccall(p.glBindTexture, Cvoid, (UInt32, UInt32), S.GL_TEXTURE_2D, 0)
    return true
end

# Run immediately before Strata's normal UI pass. An invalid shader or a
# missing target leaves the caller free to populate the CPU image instead.
bind_inputs!(::Nothing, a) = nothing
function render_field!(a::FieldPass, list::DrawList, image::Texture2D, tick::Float32, inputs = nothing)
    g = a.backend
    a.prog != 0 && a.vao != 0 && a.fbo != 0 && S._gl_is_live(g) || return false
    a.needs_grid && a.source == 0 && return false
    isfinite(tick) || return false
    slot = 0
    for i in 1:list.tex_count
        if list.textures[i] === image
            slot = i
            break
        end
    end
    slot > 0 || return false
    S._gl_sync_textures!(g, list)
    p = g.procs
    ccall(p.glBindFramebuffer, Cvoid, (UInt32,UInt32), S.GL_FRAMEBUFFER, a.fbo)
    ccall(p.glFramebufferTexture2D, Cvoid, (UInt32,UInt32,UInt32,UInt32,Cint),
          S.GL_FRAMEBUFFER, S.GL_COLOR_ATTACHMENT0, S.GL_TEXTURE_2D, g.img_gl_ids[slot], 0)
    ok = ccall(p.glCheckFramebufferStatus, UInt32, (UInt32,), S.GL_FRAMEBUFFER) == S.GL_FRAMEBUFFER_COMPLETE
    if ok
        ccall(p.glViewport, Cvoid, (Cint,Cint,Cint,Cint), 0, 0, image.width, image.height)
        ccall(p.glDisable, Cvoid, (UInt32,), S.GL_SCISSOR_TEST)
        ccall(p.glUseProgram, Cvoid, (UInt32,), a.prog)
        ccall(p.glUniform1f, Cvoid, (Cint,Float32), a.loc, tick)
        bind_inputs!(inputs, a)
        ccall(p.glActiveTexture, Cvoid, (UInt32,), S.GL_TEXTURE0)
        ccall(p.glBindTexture, Cvoid, (UInt32,UInt32), S.GL_TEXTURE_2D, a.source)
        ccall(p.glBindVertexArray, Cvoid, (UInt32,), a.vao)
        ccall(p.glDrawArrays, Cvoid, (UInt32,Cint,Cint), S.GL_TRIANGLES, 0, 3)
        ccall(p.glBindVertexArray, Cvoid, (UInt32,), 0)
        ccall(p.glBindTexture, Cvoid, (UInt32,UInt32), S.GL_TEXTURE_2D, 0)
        ccall(p.glUseProgram, Cvoid, (UInt32,), 0)
        ccall(p.glViewport, Cvoid, (Cint,Cint,Cint,Cint), 0, 0, g.drawable_width, g.drawable_height)
    end
    ccall(p.glBindFramebuffer, Cvoid, (UInt32,UInt32), S.GL_FRAMEBUFFER, 0)
    return ok
end
