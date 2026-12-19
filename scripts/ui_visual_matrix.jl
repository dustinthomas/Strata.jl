# Cross-renderer visual checks for the responsive UI. No stored image updates.
using Strata
using Test
include(joinpath(@__DIR__, "..", "examples", "responsive", "dashboard.jl"))

const MATRIX_WINDOWS = ((480, 800, 1), (1440, 900, 2), (1920, 1080, 3), (2560, 1440, 4))
const MATRIX_DENSITIES = (DENSITY_COMPACT, DENSITY_STANDARD, DENSITY_COMFORTABLE, DENSITY_TOUCH)
const MATRIX_SCALES = (1f0, 1.25f0, 1.5f0, 2f0)

function check_relay_layout(ui, cols, w, h)
    pause = widget_rect(ui, widget_id("pause"))
    @test pause.x + pause.w <= w
    @test pause.h == density_metrics(ui).button_h
    first = widget_rect(ui, widget_id(1))
    @test 0 <= first.x && pause.y + pause.h <= first.y < h
    for i in eachindex(RELAY_CHANNELS)
        card = widget_rect(ui, widget_id(i))
        @test card.w == first.w && card.h > 0 && card.x + card.w <= w
        if i > cols
            above = widget_rect(ui, widget_id(i - cols))
            @test card.x == above.x && card.y >= above.y + above.h
        end
        if mod1(i, cols) != 1
            prev = widget_rect(ui, widget_id(i - 1))
            @test card.x >= prev.x + prev.w && card.y == prev.y
        end
        for key in ("inspect", "trace")
            item = widget_rect(ui, widget_id(i, widget_id(key)))
            @test item.w > 0 && item.h > 0
            @test card.x <= item.x && item.x + item.w <= card.x + card.w + 0.01f0
            @test card.y <= item.y && item.y + item.h <= card.y + card.h + 0.01f0
        end
    end
end

function raster_pair(list, atlas, bg, w, h, sx, sy)
    cpu, tiled = Framebuffer(w, h), Framebuffer(w, h)
    clear!(cpu, bg)
    clear!(tiled, bg)
    work = TileWork(tiled; ntiles = 4)
    execute!(cpu, list, atlas, sx, sy)
    execute_tiled!(tiled, list, atlas, work, sx, sy)
    @test cpu.pixels == tiled.pixels
    @test count(!=(cpu.pixels[1]), cpu.pixels) > w * h ÷ 8
    return cpu
end

function gl_comparison(gl, list, bg, w, h, pixels)
    execute!(gl, list, bg)
    gl_finish!(gl)
    @test gl_read_framebuffer!(gl, pixels)
    # Use actual drawable dimensions on Retina and fractional-scale desktops.
    dw, dh = Int(gl.drawable_width), Int(gl.drawable_height)
    ref = Framebuffer(dw, dh)
    clear!(ref, bg)
    execute!(ref, list, gl.atlas, Float32(dw / w), Float32(dh / h))
    # Antialiasing and blending differ. Compare visible RGB channels.
    delta = 0
    for i in eachindex(pixels)
        a, b = pixels[i], ref.pixels[i]
        for shift in (0, 8, 16)
            delta += abs(Int((a >> shift) & 0xff) - Int((b >> shift) & 0xff))
        end
    end
    @test count(!=(pixels[1]), pixels) > dw * dh ÷ 8
    return delta / (3 * dw * dh)
end

function matrix_case(atlas, gl, w, h, cols, density, scale, light, out, report)
    ui = UIContext(atlas, InputState(); theme = light ? light_theme() : default_theme())
    app = RelayDashboard()
    app.density = density
    list, metrics = DrawList(32768), AppMetrics()
    wf, hf = Float32(w), Float32(h)
    step_relay!(app, ui.input, 0.125f0, wf, hf)
    build_relay!(list, app, ui, wf, hf, metrics)
    build_relay!(list, app, ui, wf, hf, metrics)
    @test (@allocated build_relay!(list, app, ui, wf, hf, metrics)) == 0
    check_relay_layout(ui, cols, w, h)
    dw, dh = round(Int, w * scale), round(Int, h * scale)
    fb = raster_pair(list, atlas, ui.theme.bg, dw, dh, scale, scale)
    theme = light ? "light" : "dark"
    name = "$(w)-$(density)-$(theme)-$(scale)x"
    err = ""
    if gl !== nothing
        pixels = UInt32[]
        mae = gl_comparison(gl, list, ui.theme.bg, w, h, pixels)
        @test mae < 5
        err = string(round(mae; digits = 3))
        if out !== nothing
            @test export_png(joinpath(out, name * "-gl.png"), pixels, Int(gl.drawable_width), Int(gl.drawable_height))
        end
    end
    if out !== nothing
        @test export_png(joinpath(out, name * "-cpu.png"), fb)
    end
    println(report, w, ',', h, ',', cols, ',', density, ',', theme, ',', scale, ',', dw, ',', dh, ',', err)
end

function run_visual_matrix(; cpu_only = false, snapshots = false)
    atlas = Strata._load_app_atlas(AppConfig())
    atlas.loaded || error("A TrueType font is required for the matrix")
    dir = joinpath(@__DIR__, "..", "build", "ui_matrix")
    mkpath(dir)
    open(joinpath(dir, "results.csv"), "w") do report
        println(report, "width,height,columns,density,theme,cpu_scale,cpu_width,cpu_height,gl_mean_rgb_error")
        @testset "Responsive visual matrix" begin
            for (row, (w, h, cols)) in enumerate(MATRIX_WINDOWS)
                gl = cpu_only ? nothing : gl_create_backend("UI matrix", w, h, atlas; hidden = true, vsync = false)
                try
                    for (col, density) in enumerate(MATRIX_DENSITIES), light in (false, true)
                        scale = MATRIX_SCALES[mod1(row + col - 1, 4)]
                        @testset "$w × $h / $density / light=$light / $scale" begin
                            matrix_case(atlas, gl, w, h, cols, density, scale, light,
                                        snapshots ? dir : nothing, report)
                        end
                    end
                finally
                    gl === nothing || gl_destroy!(gl)
                end
            end
        end
    end
end

run_visual_matrix(; cpu_only = "--cpu-only" in ARGS, snapshots = "--snapshots" in ARGS)
