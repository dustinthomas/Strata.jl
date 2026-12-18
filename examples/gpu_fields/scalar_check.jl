using Test
include("pass.jl")
include("grid.jl")
include("palette.jl")
include("scalar.jl")

function display_field!(s, list, target, cpu, grid, scale)
    reset!(list)
    r = Rect(0, 0, 512, 256)
    draw!(list, r, target)
    accelerated = scalar!(s, list, target, grid, scale)
    if !accelerated
        refresh!(cpu, grid, scale)
        reset!(list)
        draw!(list, r, cpu.texture)
    end
    g = s.pass.backend
    execute!(g, list, rgba(0,0,0))
    ccall(g.procs.glFinish, Cvoid, ())
    return accelerated
end

function check_scalar(g, grid, out)
    s = ScalarPass(g)
    @test s !== nothing
    list = DrawList(64)
    target = Texture2D(size(grid.samples)...)
    cpu = FieldImage(grid)
    hardware, reference = zeros(UInt32, 512*256), zeros(UInt32, 512*256)
    try
        for palette in (CMAP_VIRIDIS, CMAP_INFERNO, CMAP_PLASMA, CMAP_GRAYSCALE)
            for (low, high) in ((-1, 1), (0, 1), (0, 0), (-floatmax(Float32), floatmax(Float32)))
                scale = Scale(palette, low, high)
                @test display_field!(s, list, target, cpu, grid, scale)
                @test S.dev_capture_frame_png!(g, hardware, joinpath(out, "gpu.png"))
                s.limit = 1
                @test !display_field!(s, list, target, cpu, grid, scale)
                @test S.dev_capture_frame_png!(g, reference, joinpath(out, "cpu.png"))
                @test all(hardware .== reference)
                s.limit = 2048
                @test s.grid_bytes == sizeof(grid.samples)
                @test s.palette_bytes == Int(palette)*4100
            end
        end
        data = copy(grid.samples)
        publish_grid!(grid, data)
        @test display_field!(s, list, target, cpu, grid, cpu.scale)
        @test s.grid_bytes == 2*sizeof(data)
        @test (@allocated display_field!(s, list, target, cpu, grid, cpu.scale)) == 0
        @test !scalar!(s, list, Texture2D(1,1), grid, cpu.scale)
        close(s)
        @test !display_field!(s, list, target, cpu, grid, cpu.scale)
    finally
        close(s)
    end
end

@testset "Scalar texture and CPU fallback" begin
    a = S._load_app_atlas(AppConfig())
    data = Float32[-1 1; 0 NaN; 0.5 Inf; -Inf 0.25]
    grid = GridSnapshot(GridAxis(0,1,4,"m"), GridAxis(0,1,2,"m"), "K", data)
    out = mkpath(joinpath("build", "scalar"))
    for _ in 1:2
        g = gl_create_backend("Field",512,256,a;hidden=true,vsync=false)
        try
            check_scalar(g, grid, out)
        finally
            gl_destroy!(g)
        end
    end
end
