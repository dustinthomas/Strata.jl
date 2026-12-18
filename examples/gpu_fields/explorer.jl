using Strata
include("grid.jl")
include("palette.jl")
include("inspection.jl")
using .ScalarFields, .FieldColors, .Inspection

mutable struct Explorer
    image::FieldImage
    probe::Probe
    mode::Matrix{Float32}
    work::Matrix{Float32}
    step::Int
end

function membrane_image()
    x = GridAxis(0, 0.01, 512, "m")
    y = GridAxis(0, 0.01, 256, "m")
    samples = Float32[10 * sinpi(3 * (i - 0.5) / x.count) * sinpi(2 * (j - 0.5) / y.count)
                      for i in 1:x.count, j in 1:y.count]
    samples[380:392, 84:96] .= NaN32
    field = GridSnapshot(x, y, "mm", samples)
    probe = Probe(field)
    Inspection.select!(probe, 86, 64) # start near an antinode
    return Explorer(FieldImage(field), probe, samples, similar(samples), 0)
end

function explorer_frame!(list::DrawList, app::Explorer, ui::UIContext,
                         w::Float32, h::Float32, metrics::AppMetrics)
    image, probe = app.image, app.probe
    reset!(list)
    begin_frame!(ui, Rect(0f0, 0f0, w, h), 0.016f0)
    begin_vstack!(ui; padding = Edges(20f0), gap = 12f0, align = ALIGN_START, weight = 1f0)
    ui_label!(ui, "Membrane displacement"; bold = true, size_px = 20f0)
    if w < 640f0 || h < 420f0
        ui_label!(ui, "Enlarge the window to view the field.")
        end_container!(ui)
        end_frame!(ui, list)
        return nothing
    end
    palette_controls!(ui, image, image.source)
    begin_hstack!(ui; gap = 12f0, height = 32f0, align = ALIGN_CENTER)
    if ui_button!(ui, widget_id("field.step"), "Step"; min_w = 64f0)
        app.step = mod(app.step + 1, 60)
        amplitude = cospi(Float32(app.step) / 30f0)
        @. app.work = app.mode * amplitude
        publish_grid!(image.source, app.work)
        refresh!(image, image.source)
    end
    ui_label!(ui, "Click to probe   /   Scroll to zoom   /   Right-drag to pan   /   Arrows   /   Home"; size_px = 14f0)
    end_container!(ui)
    width = min(w - 40f0, (h - 282f0) * 2f0)
    id = widget_id("field.image")
    ui_canvas!(ui, id; width, height = width / 2f0, weight = 0f0)
    end_container!(ui)
    end_base!(ui, list)
    canvas, active = begin_canvas!(ui, list, id)
    r = Rect(canvas.x, canvas.y, width, width / 2f0)
    if active
        if ui.input.mouse_clicked && cell_under(probe, r, ui.input.mouse_x, ui.input.mouse_y) != (0, 0)
            clear_focus!(ui)
        end
        interact!(probe, r, ui.input, ui.focus.focused_id == WIDGET_ID_NONE)
    end
    observe!(probe, image.source)
    draw_probe!(list, probe, r, image.texture)
    end_canvas!(ui, list)
    readout!(list, ui.atlas, probe, r.x, r.y + r.h + 12f0, ui.theme.text)
    Inspection.trace!(list, probe, Rect(r.x + 488f0, r.y + r.h + 6f0, max(80f0, r.w - 488f0), 26f0), image.scale, ui.theme.accent)
    legend!(list, ui.atlas, image, Rect(r.x, r.y + r.h + 42f0, max(360f0, r.w), 64f0), ui.theme.text)
    end_overlays!(ui, list)
    return nothing
end

if abspath(PROGRAM_FILE) == @__FILE__
    config = AppConfig(title = "Strata field explorer", width = 880, height = 702,
                       vsync = true, idle_wait = true, frames = 20)
    exit(run_app!(membrane_image(), explorer_frame!; config, args = ARGS))
end
