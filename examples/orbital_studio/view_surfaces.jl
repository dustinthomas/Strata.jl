# Surface lab: elevation, gradient direction, inset highlight, and glass.

const ELEV_NOTE = ("No shadow", "Tight contact", "Raised card", "Floating card")
const GRAD_NAME = ("VERTICAL", "HORIZONTAL", "DIAGONAL", "INSET")
const GLASS_NAME = ("THEME GLASS", "HEAVY BLUR", "LAYOUT WIDGET", "STACKED")

function place_surface_glass!(ui::UIContext, g::Geom, dy::Float32)::Nothing
    row = offset_rect(row_of(g, 2, SURFACE_HEADER), dy)
    cell = cell_of(row, 4, 2, SURFACE_LABEL_H, SURFACE_PAD)
    begin_free_canvas!(ui; width = g.w, height = g.h)
    begin_free_item!(ui, cell.x, cell.y, cell.w, cell.h)
    begin_glass_panel!(ui, studio_glass(; blur = 18.0f0, glow = 10.0f0, tint_a = 72, radius = 16.0f0);
                       padding = Edges(16.0f0), gap = 8.0f0)
    begin_hstack!(ui; gap = 10.0f0, align = ALIGN_CENTER)
    ui_icon!(ui, ICON_EXPAND; size = 20.0f0, color = C_CYAN)
    ui_label!(ui, "GLASS PANEL"; size_px = 15.0f0, color = C_INK, bold = true)
    end_container!(ui)
    ui_label!(ui, "Icon and label inside the blur"; size_px = 13.0f0, color = C_SOFT)
    end_container!(ui)
    end_container!(ui)
    end_container!(ui)
    return nothing
end

function draw_surfaces!(list::DrawList, app::StudioApp, ui::UIContext, g::Geom, dy::Float32)::Nothing
    atlas = ui.atlas
    header = offset_rect(Rect(g.content.x, g.content.y, g.content.w, SURFACE_HEADER), dy)
    draw_kicker!(list, atlas, header.x + 4.0f0, header.y + 22.0f0, "SURFACE LAB", C_CYAN; size = 12.0f0, tracking = 2.4f0)
    draw_run!(list, atlas, header.x + 4.0f0, header.y + 54.0f0, "Panel paint", 28.0f0, C_INK; bold = true)
    draw_run!(list, atlas, header.x + 210.0f0, header.y + 52.0f0,
              "Elevation, gradient fills, inset highlights, glass.", 15.0f0, C_SOFT)
    _draw_elevation_row!(list, app, atlas, offset_rect(row_of(g, 0, SURFACE_HEADER), dy))
    _draw_gradient_row!(list, app, atlas, offset_rect(row_of(g, 1, SURFACE_HEADER), dy))
    _draw_glass_row!(list, app, atlas, offset_rect(row_of(g, 2, SURFACE_HEADER), dy))
    return nothing
end

function _stage!(list::DrawList, plate::Rect)::Nothing
    # Lighter than the cards so elevation shadows read as contact, not as more navy.
    draw!(list, RoundedRect(plate.x, plate.y, plate.w, plate.h, 18.0f0), Fill(rgba(78, 98, 128, 255)))
    draw!(list, RoundedRect(plate.x, plate.y, plate.w, plate.h, 18.0f0), Stroke(rgba(186, 210, 230, 36), 1.0f0))
    return nothing
end

function _draw_elevation_row!(list::DrawList, app::StudioApp, atlas::SDFFontAtlas, row::Rect)::Nothing
    draw_kicker!(list, atlas, row.x + 8.0f0, row.y + 16.0f0, "ELEVATION", C_SOFT; size = 12.0f0, tracking = 1.8f0)
    plate = plate_of(row, SURFACE_LABEL_H)
    _stage!(list, plate)
    for i in 0:3
        r = cell_of(row, 4, i, SURFACE_LABEL_H, SURFACE_PAD)
        elev = ELEVS[i + 1]
        paint_panel!(list, app, r, elev;
                     top = rgba(34, 50, 78), bot = rgba(16, 24, 40),
                     angle = 0.2f0, radius = 16.0f0, inset_a = 110,
                     border = rgba(190, 220, 240, 110), border2 = rgba(190, 220, 240, 28))
        _, blur, yoff = elevation_shadow(app.tokens, elev)
        draw_kicker!(list, atlas, r.x + 16.0f0, r.y + 28.0f0, ELEV_NAMES[i + 1], C_CYAN; size = 12.0f0, tracking = 1.4f0)
        draw_run!(list, atlas, r.x + 16.0f0, r.y + 58.0f0, "Shadow blur", 14.0f0, C_SOFT)
        num_b = r.y + min(118.0f0, r.h * 0.55f0)
        draw_int_at!(list, atlas, r.x + 16.0f0, num_b, round(Int32, blur), 40.0f0, C_INK)
        uw = measure_int_width(atlas, round(Int32, blur), 40.0f0)
        draw_run!(list, atlas, r.x + 24.0f0 + uw, num_b, "px", 16.0f0, C_MUTED)
        draw_run!(list, atlas, r.x + 16.0f0, num_b + 32.0f0, "Offset", 13.0f0, C_DIM)
        draw_fixed_at!(list, atlas, r.x + 78.0f0, num_b + 32.0f0, yoff, 16.0f0, C_SOFT)
        draw_run!(list, atlas, r.x + 16.0f0, r.y + r.h - 22.0f0, ELEV_NOTE[i + 1], 14.0f0, C_SOFT)
    end
    return nothing
end

function _chip!(list::DrawList, atlas::SDFFontAtlas, r::Rect, text::String, color::ColorRGBA)::Nothing
    chip = Rect(r.x + 14.0f0, r.y + r.h - 46.0f0, r.w - 28.0f0, 32.0f0)
    chip.h < 20.0f0 && return nothing
    draw!(list, RoundedRect(chip.x, chip.y, chip.w, chip.h, 10.0f0), Fill(rgba(6, 10, 18, 176)))
    base = text_baseline_at_center(atlas, chip.y + chip.h * 0.5f0, 12.0f0; bold = true)
    draw_run_centered!(list, atlas, chip.x + chip.w * 0.5f0, base, text, 12.0f0, color; bold = true, tracking = 1.5f0)
    return nothing
end

function _draw_gradient_row!(list::DrawList, app::StudioApp, atlas::SDFFontAtlas, row::Rect)::Nothing
    draw_kicker!(list, atlas, row.x + 8.0f0, row.y + 16.0f0, "GRADIENTS AND INSET", C_SOFT; size = 12.0f0, tracking = 1.8f0)
    plate = plate_of(row, SURFACE_LABEL_H)
    _stage!(list, plate)
    angles = (0.0f0, 1.5707963f0, 0.7853982f0, 0.9f0)
    tops = (rgba(56, 189, 248), rgba(251, 191, 36), rgba(45, 212, 191), rgba(18, 28, 48))
    bots = (rgba(15, 23, 42), rgba(244, 63, 94), rgba(99, 102, 241), rgba(10, 16, 32))
    for i in 0:2
        r = cell_of(row, 4, i, SURFACE_LABEL_H, SURFACE_PAD)
        paint_panel!(list, app, r, ELEV_MD;
                     top = tops[i + 1], bot = bots[i + 1], angle = angles[i + 1],
                     radius = 16.0f0, inset_a = 80, bw = 1.1f0,
                     border = rgba(255, 255, 255, 90), border2 = rgba(255, 255, 255, 16))
        _chip!(list, atlas, r, GRAD_NAME[i + 1], C_INK)
    end
    r = cell_of(row, 4, 3, SURFACE_LABEL_H, SURFACE_PAD)
    draw!(list, RoundedRect(r.x - 2.0f0, r.y - 2.0f0, r.w + 4.0f0, r.h + 4.0f0, 18.0f0),
          GradientStroke(C_CYAN, C_VIOLET, 2.4f0, 0.8f0))
    gap = 10.0f0
    sw = (r.w - 28.0f0 - gap) * 0.5f0
    sh = max(r.h - 64.0f0, 36.0f0)
    left = Rect(r.x + 14.0f0, r.y + 14.0f0, sw, sh)
    right = Rect(left.x + sw + gap, left.y, sw, sh)
    paint_panel!(list, app, left, ELEV_SM;
                 top = rgba(48, 92, 140), bot = rgba(16, 28, 52),
                 angle = 0.4f0, radius = 12.0f0, inset_a = 210, inset_w = 2.6f0,
                 border = rgba(220, 244, 255, 140), border2 = rgba(220, 244, 255, 20))
    paint_panel!(list, app, right, ELEV_SM;
                 top = rgba(48, 92, 140), bot = rgba(16, 28, 52),
                 angle = 0.4f0, radius = 12.0f0, inset_a = 0, inset_w = 0.0f0,
                 border = rgba(220, 244, 255, 50), border2 = rgba(220, 244, 255, 16))
    lb = text_baseline_at_center(atlas, left.y + left.h * 0.5f0, 13.0f0; bold = true)
    draw_run_centered!(list, atlas, left.x + left.w * 0.5f0, lb, "INSET", 13.0f0, C_INK; bold = true, tracking = 1.3f0)
    draw_run_centered!(list, atlas, right.x + right.w * 0.5f0, lb, "FLAT", 13.0f0, C_SOFT; bold = true, tracking = 1.3f0)
    cap = text_baseline_at_center(atlas, r.y + r.h - 22.0f0, 12.0f0; bold = true)
    draw_run_centered!(list, atlas, r.x + r.w * 0.5f0, cap, "GLOWING BORDER", 12.0f0, C_CYAN; bold = true, tracking = 1.4f0)
    return nothing
end

function _draw_glass_row!(list::DrawList, app::StudioApp, atlas::SDFFontAtlas, row::Rect)::Nothing
    draw_kicker!(list, atlas, row.x + 8.0f0, row.y + 16.0f0, "GLASS", C_SOFT; size = 12.0f0, tracking = 1.8f0)
    c0 = cell_of(row, 4, 0, SURFACE_LABEL_H, SURFACE_PAD)
    c1 = cell_of(row, 4, 1, SURFACE_LABEL_H, SURFACE_PAD)
    c2 = cell_of(row, 4, 2, SURFACE_LABEL_H, SURFACE_PAD)
    c3 = cell_of(row, 4, 3, SURFACE_LABEL_H, SURFACE_PAD)
    draw_glass!(list, c0, glass_style(app.theme))
    draw_glass!(list, c1, studio_glass(; blur = 28.0f0, glow = 16.0f0, tint_a = 64, radius = 16.0f0, reuse = true))
    _glass_caption!(list, atlas, c0, GLASS_NAME[1])
    _glass_caption!(list, atlas, c1, GLASS_NAME[2])
    cap = text_baseline_at_center(atlas, c2.y + c2.h - 28.0f0, 12.0f0; bold = true)
    draw_run_centered!(list, atlas, c2.x + c2.w * 0.5f0, cap, "BEGIN GLASS PANEL", 12.0f0, C_CYAN; bold = true, tracking = 1.3f0)

    for k in 2:-1:0
        rr = Rect(c3.x + 12.0f0 + Float32(k) * 12.0f0,
                  c3.y + 12.0f0 + Float32(k) * 14.0f0,
                  c3.w - 48.0f0, c3.h - 52.0f0)
        elev = k == 0 ? ELEV_LG : (k == 1 ? ELEV_MD : ELEV_SM)
        top = k == 0 ? rgba(36, 58, 92) : rgba(28, 44, 70)
        paint_panel!(list, app, rr, elev;
                     top = top, bot = rgba(12, 18, 32),
                     angle = 0.3f0, radius = 14.0f0, inset_a = k == 0 ? 120 : 40,
                     border = rgba(190, 220, 240, k == 0 ? 130 : 60),
                     border2 = rgba(190, 220, 240, 20))
    end
    front = Rect(c3.x + 12.0f0, c3.y + 12.0f0, c3.w - 48.0f0, c3.h - 52.0f0)
    draw_kicker!(list, atlas, front.x + 16.0f0, front.y + 32.0f0, "STACKED", C_CYAN; size = 12.0f0, tracking = 1.6f0)
    draw_run!(list, atlas, front.x + 16.0f0, front.y + 60.0f0, "Three elevations", 16.0f0, C_INK; bold = true)
    return nothing
end

function _glass_caption!(list::DrawList, atlas::SDFFontAtlas, r::Rect, text::String)::Nothing
    base = text_baseline_at_center(atlas, r.y + r.h - 28.0f0, 12.0f0; bold = true)
    draw_run_centered!(list, atlas, r.x + r.w * 0.5f0, base, text, 12.0f0, C_INK; bold = true, tracking = 1.4f0)
    return nothing
end
