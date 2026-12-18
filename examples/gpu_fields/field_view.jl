using Strata
include("grid.jl")
include("palette.jl")
include("inspection.jl")
using .ScalarFields, .FieldColors, .Inspection

function explorer_frame!(list::DrawList, app, ui::UIContext,
                         w::Float32, h::Float32, metrics::AppMetrics)
    image, probe = app.image, app.probe
    reset!(list)
    begin_frame!(ui, Rect(0f0, 0f0, w, h), 0.016f0)
    begin_vstack!(ui; padding = Edges(20f0), gap = 12f0, align = ALIGN_START, weight = 1f0)
    ui_label!(ui, title(app); bold = true, size_px = 20f0)
    if w < 640f0 || h < 420f0
        ui_label!(ui, "Enlarge the window to view the field.")
        end_container!(ui)
        end_frame!(ui, list)
        return nothing
    end
    begin_hstack!(ui; gap = 12f0, height = 32f0, align = ALIGN_CENTER)
    if ui_button!(ui, widget_id("field.play"), app.playing ? "Pause" : "Run"; fixed_w = 82f0)
        app.playing = !app.playing
    end
    step = ui_button!(ui, widget_id("field.step"), "Step"; fixed_w = 74f0)
    step && (app.playing = false)
    if ui_button!(ui, widget_id("field.reset"), "Reset"; fixed_w = 82f0)
        app.playing = false
        restart!(app)
        probe.count = probe.cursor = 0
    elseif app.playing || step
        advance!(app)
    end
    ui_label!(ui, "Click to probe   /   Scroll to zoom   /   Right-drag to pan"; size_px = 13f0)
    end_container!(ui)
    palette_controls!(ui, image, image.source)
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
