# Portable GPU shader sources (GLSL ES 3.00 for WebGL2 and OpenGL 3.30 Core).
# `shaders/es300/*.glsl` are read at compile/include time (recording `Base.include_dependency`
# for precompile invalidation) so trimmed binaries and WasmGC builds perform zero runtime
# file I/O while keeping a single source of truth.

@enum GpuShaderKind::UInt8 begin
    GPU_SHADER_MAIN_VERT   = 0x01
    GPU_SHADER_MAIN_FRAG   = 0x02
    GPU_SHADER_KAWASE_VERT = 0x03
    GPU_SHADER_KAWASE_FRAG = 0x04
end
"""
    GpuShaderKind
    GPU_SHADER_MAIN_VERT
    GPU_SHADER_MAIN_FRAG
    GPU_SHADER_KAWASE_VERT
    GPU_SHADER_KAWASE_FRAG

Shader stage/program selector (`UInt8` enum) for [`gpu_shader_source`](@ref) and [`gpu_shader_filename`](@ref).
"""
GpuShaderKind, GPU_SHADER_MAIN_VERT, GPU_SHADER_MAIN_FRAG, GPU_SHADER_KAWASE_VERT, GPU_SHADER_KAWASE_FRAG

@enum GpuShaderTarget::UInt8 begin
    GPU_SHADER_ES300 = 0x01
    GPU_SHADER_GL330 = 0x02
end
"""
    GpuShaderTarget
    GPU_SHADER_ES300
    GPU_SHADER_GL330

Target GLSL dialect (`UInt8` enum) for [`gpu_shader_source`](@ref): WebGL2 (`#version 300 es`)
or desktop OpenGL 3.3 Core (`#version 330 core`).
"""
GpuShaderTarget, GPU_SHADER_ES300, GPU_SHADER_GL330

const _GPU_SHADER_REL_MAIN_VERT   = "shaders/es300/main.vert.glsl"
const _GPU_SHADER_REL_MAIN_FRAG   = "shaders/es300/main.frag.glsl"
const _GPU_SHADER_REL_KAWASE_VERT = "shaders/es300/kawase.vert.glsl"
const _GPU_SHADER_REL_KAWASE_FRAG = "shaders/es300/kawase.frag.glsl"

function _load_es300_shader(rel::String)::String
    path = normpath(joinpath(@__DIR__, "..", rel))
    Base.include_dependency(path)
    return replace(read(path, String), "\r\n" => "\n")
end

function _glsl_es300_to_gl330(src::String)::String
    prefix = "#version 300 es\n"
    startswith(src, prefix) || error("Expected ES 3.00 shader to start with '#version 300 es'")
    pos = ncodeunits(prefix) + 1
    n = ncodeunits(src)
    while pos <= n
        nl = findnext('\n', src, pos)
        line_end = nl === nothing ? n : nl
        line = SubString(src, pos, line_end)
        if startswith(line, "precision ") && endswith(rstrip(line), ';')
            pos = line_end + 1
        else
            break
        end
    end
    return "#version 330 core\n" * SubString(src, pos, n)
end

const _GPU_SHADER_MAIN_VERT_ES300   = _load_es300_shader(_GPU_SHADER_REL_MAIN_VERT)
const _GPU_SHADER_MAIN_FRAG_ES300   = _load_es300_shader(_GPU_SHADER_REL_MAIN_FRAG)
const _GPU_SHADER_KAWASE_VERT_ES300 = _load_es300_shader(_GPU_SHADER_REL_KAWASE_VERT)
const _GPU_SHADER_KAWASE_FRAG_ES300 = _load_es300_shader(_GPU_SHADER_REL_KAWASE_FRAG)

const _GPU_SHADER_MAIN_VERT_GL330   = _glsl_es300_to_gl330(_GPU_SHADER_MAIN_VERT_ES300)
const _GPU_SHADER_MAIN_FRAG_GL330   = _glsl_es300_to_gl330(_GPU_SHADER_MAIN_FRAG_ES300)
const _GPU_SHADER_KAWASE_VERT_GL330 = _glsl_es300_to_gl330(_GPU_SHADER_KAWASE_VERT_ES300)
const _GPU_SHADER_KAWASE_FRAG_GL330 = _glsl_es300_to_gl330(_GPU_SHADER_KAWASE_FRAG_ES300)

"""
    gpu_shader_source(kind::GpuShaderKind, target::GpuShaderTarget = GPU_SHADER_ES300) -> String

Return the compile-time embedded GLSL source string for `kind` and `target` (`0 B` allocation).
Defaults to `GPU_SHADER_ES300` (WebGL2 `#version 300 es`); `GPU_SHADER_GL330` returns the
desktop OpenGL 3.3 Core variant derived from the same source.
"""
@inline function gpu_shader_source(kind::GpuShaderKind, target::GpuShaderTarget = GPU_SHADER_ES300)::String
    if target == GPU_SHADER_ES300
        if kind == GPU_SHADER_MAIN_VERT
            return _GPU_SHADER_MAIN_VERT_ES300
        elseif kind == GPU_SHADER_MAIN_FRAG
            return _GPU_SHADER_MAIN_FRAG_ES300
        elseif kind == GPU_SHADER_KAWASE_VERT
            return _GPU_SHADER_KAWASE_VERT_ES300
        else
            return _GPU_SHADER_KAWASE_FRAG_ES300
        end
    else
        if kind == GPU_SHADER_MAIN_VERT
            return _GPU_SHADER_MAIN_VERT_GL330
        elseif kind == GPU_SHADER_MAIN_FRAG
            return _GPU_SHADER_MAIN_FRAG_GL330
        elseif kind == GPU_SHADER_KAWASE_VERT
            return _GPU_SHADER_KAWASE_VERT_GL330
        else
            return _GPU_SHADER_KAWASE_FRAG_GL330
        end
    end
end

"""
    gpu_shader_filename(kind::GpuShaderKind) -> String

Return the repository-relative path to the shipped GLSL ES 3.00 file for `kind` (`0 B` allocation).
"""
@inline function gpu_shader_filename(kind::GpuShaderKind)::String
    if kind == GPU_SHADER_MAIN_VERT
        return _GPU_SHADER_REL_MAIN_VERT
    elseif kind == GPU_SHADER_MAIN_FRAG
        return _GPU_SHADER_REL_MAIN_FRAG
    elseif kind == GPU_SHADER_KAWASE_VERT
        return _GPU_SHADER_REL_KAWASE_VERT
    else
        return _GPU_SHADER_REL_KAWASE_FRAG
    end
end
