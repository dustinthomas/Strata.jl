# Portable GLSL ES 3.00 shader source tests (ADR-0016 D3, PR 02).

const _GS = Strata

@testset "Portable GLSL ES 3.00 & GL 3.30 single-source shaders" begin
    # Symbols stay unexported until PR 05
    exported = Set(names(Strata))
    for sym in (
        :GpuShaderKind, :GPU_SHADER_MAIN_VERT, :GPU_SHADER_MAIN_FRAG,
        :GPU_SHADER_KAWASE_VERT, :GPU_SHADER_KAWASE_FRAG,
        :GpuShaderTarget, :GPU_SHADER_ES300, :GPU_SHADER_GL330,
        :gpu_shader_source, :gpu_shader_filename,
    )
        @test !(sym in exported)
        @test isdefined(Strata, sym)
    end

    kinds = (
        _GS.GPU_SHADER_MAIN_VERT,
        _GS.GPU_SHADER_MAIN_FRAG,
        _GS.GPU_SHADER_KAWASE_VERT,
        _GS.GPU_SHADER_KAWASE_FRAG,
    )
    expected_files = (
        "shaders/es300/main.vert.glsl",
        "shaders/es300/main.frag.glsl",
        "shaders/es300/kawase.vert.glsl",
        "shaders/es300/kawase.frag.glsl",
    )

    repo_root = normpath(joinpath(@__DIR__, "..", ".."))
    for (k, rel) in zip(kinds, expected_files)
        @test _GS.gpu_shader_filename(k) == rel
        disk_path = joinpath(repo_root, rel)
        @test isfile(disk_path)
        disk_src = replace(read(disk_path, String), "\r\n" => "\n")

        es_src = _GS.gpu_shader_source(k)
        @test es_src == _GS.gpu_shader_source(k, _GS.GPU_SHADER_ES300)
        @test es_src == disk_src
        @test startswith(es_src, "#version 300 es\n")
        @test occursin("precision highp float;", es_src)
        @test occursin("precision highp int;", es_src)
        if k == _GS.GPU_SHADER_MAIN_FRAG || k == _GS.GPU_SHADER_KAWASE_FRAG
            @test occursin("precision highp sampler2D;", es_src)
        end

        gl_src = _GS.gpu_shader_source(k, _GS.GPU_SHADER_GL330)
        @test startswith(gl_src, "#version 330 core\n")
        @test !occursin("precision highp", gl_src)

        # Single source of truth: body after prelude is identical
        es_body = _GS._glsl_es300_to_gl330(es_src)
        @test es_body == gl_src
    end

    # GLBackend uses exact same single-source GL 3.30 strings
    @test _GS._GL_VERT_SRC === _GS.gpu_shader_source(_GS.GPU_SHADER_MAIN_VERT, _GS.GPU_SHADER_GL330)
    @test _GS._GL_FRAG_SRC === _GS.gpu_shader_source(_GS.GPU_SHADER_MAIN_FRAG, _GS.GPU_SHADER_GL330)
    @test _GS._GL_KAWASE_VERT_SRC === _GS.gpu_shader_source(_GS.GPU_SHADER_KAWASE_VERT, _GS.GPU_SHADER_GL330)
    @test _GS._GL_KAWASE_FRAG_SRC === _GS.gpu_shader_source(_GS.GPU_SHADER_KAWASE_FRAG, _GS.GPU_SHADER_GL330)

    # Zero allocations and zero dynamic dispatch
    for k in kinds, t in (_GS.GPU_SHADER_ES300, _GS.GPU_SHADER_GL330)
        @test (@allocated _GS.gpu_shader_source(k, t)) == 0
    end
    for k in kinds
        @test (@allocated _GS.gpu_shader_filename(k)) == 0
    end
    if @isdefined(assert_zero_dynamic_dispatch)
        assert_zero_dynamic_dispatch(_GS.gpu_shader_source, (_GS.GpuShaderKind, _GS.GpuShaderTarget))
        assert_zero_dynamic_dispatch(_GS.gpu_shader_filename, (_GS.GpuShaderKind,))
    end

    # Validate all 4 ES 3.00 and 4 GL 3.30 shaders with glslangValidator when available
    glslang = Sys.which("glslangValidator")
    if glslang !== nothing
        mktempdir() do tmp
            stages = (
                (_GS.GPU_SHADER_MAIN_VERT, "vert"),
                (_GS.GPU_SHADER_MAIN_FRAG, "frag"),
                (_GS.GPU_SHADER_KAWASE_VERT, "vert"),
                (_GS.GPU_SHADER_KAWASE_FRAG, "frag"),
            )
            for (i, (k, stage)) in enumerate(stages)
                for (t, tag) in ((_GS.GPU_SHADER_ES300, "es300"), (_GS.GPU_SHADER_GL330, "gl330"))
                    p = joinpath(tmp, "s$(i)_$(tag).$(stage)")
                    write(p, _GS.gpu_shader_source(k, t))
                    @test success(`$glslang -S $stage $p`)
                end
            end
        end
    end
end
