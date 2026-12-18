using Strata
include("grid.jl")
include("palette.jl")
using .ScalarFields, .FieldColors

function membrane_image()
    x = GridAxis(0, 0.01, 512, "m")
    y = GridAxis(0, 0.01, 256, "m")
    samples = Float32[10 * sinpi(3 * (i - 0.5) / x.count) * sinpi(2 * (j - 0.5) / y.count)
                      for i in 1:x.count, j in 1:y.count]
    samples[380:392, 84:96] .= NaN32
    return FieldImage(GridSnapshot(x, y, "mm", samples))
end

function explorer_frame!(list::DrawList, image::FieldImage, ui::UIContext,
                         w::Float32, h::Float32, metrics::AppMetrics)
    reset!(list)
    begin_frame!(ui, Rect(0f0, 0f0, w, h), 0.016f0)
    begin_vstack!(ui; padding = Edges(20f0), gap = 12f0, weight = 1f0)
    ui_label!(ui, "Membrane displacement"; bold = true, size_px = 20f0)
    if w < 640f0 || h < 320f0
        ui_label!(ui, "Enlarge the window to view the field.")
        end_container!(ui)
        end_frame!(ui, list)
        return nothing
    end
    palette_controls!(ui, image, image.source)
    width = min(w - 40f0, (h - 210f0) * 2f0)
    ui_image!(ui, widget_id("field.image"), image.texture; width, height = width / 2f0)
    end_container!(ui)
    end_frame!(ui, list)
    r = widget_rect(ui, widget_id("field.image"))
    legend!(list, ui.atlas, image, Rect(r.x, r.y + r.h + 14f0, max(360f0, r.w), 64f0), ui.theme.text)
    return nothing
end

if abspath(PROGRAM_FILE) == @__FILE__
    config = AppConfig(title = "Strata field explorer", width = 880, height = 630,
                       vsync = true, idle_wait = true, frames = 20)
    exit(run_app!(membrane_image(), explorer_frame!; config, args = ARGS))
end
