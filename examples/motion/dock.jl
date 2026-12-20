# Input always uses fixed slots. Only the paint rectangle follows the pose.
const DOCK_CURVE = CubicBezier(0.24f0, 1.48f0, 0.48f0, 1f0)
const DOCK_TOOLS = ((ICON_HOME, "Overview"), (ICON_LAYERS, "Lots"), (ICON_CHART, "Trends"),
                    (ICON_GAUGE, "Equipment"), (ICON_SETTINGS, "Settings"))

mutable struct MotionDock
    poses::Vector{MotionTransition}
    selected::Int
    last_ns::UInt64
end

MotionDock() = MotionDock(fill(MotionTransition(MotionValue(rgba(100, 130, 180);
    offset = Vec2(0f0, 20f0), scale = 0.8f0, opacity = 0f0)), length(DOCK_TOOLS)), 1, UInt64(0))

dock_pitch(ui, w) = clamp((w - 64f0) / length(DOCK_TOOLS), 12f0, max(90f0, density_metrics(ui).button_h * 2.2f0))

function dock_slot(w, h, i, pitch)
    return Rect((w - pitch * length(DOCK_TOOLS)) * 0.5f0 + (i - 1) * pitch,
                h * 0.5f0 - 46f0, pitch, 92f0)
end

function dock_caption!(list, ui, cx, y, label, size, color, bold)
    x = cx - measure_text_width(ui.atlas, label, size; bold) * 0.5f0
    draw_sdf_text!(list, ui.atlas, x, y, label, size, color; bold)
end

function dock_frame!(list, app, ui, w, h, dt)
    reset!(list)
    begin_frame!(ui, Rect(0f0, 0f0, w, h), dt)
    input, th = ui.input, ui.theme
    if input.last_key == KEY_SPACE
        set_motion!(ui, MotionSettings(; reduced = !motion_settings(ui).reduced))
    end
    settings = motion_settings(ui)
    pitch = dock_pitch(ui, w)
    side = min(60f0, pitch * 0.62f0)
    cx, cy = w * 0.5f0, h * 0.5f0
    draw!(list, Rect(0f0, h * 0.15f0, w, h * 0.7f0), Fill(th.surface_alt))
    dock_caption!(list, ui, cx, cy - 158f0, "WORKSPACE", 14f0, th.text_muted, true)
    rail = Rect(dock_slot(w, h, 1, pitch).x - 10f0, cy - 54f0, pitch * length(DOCK_TOOLS) + 20f0, 108f0)
    draw_glass!(list, rail, surface_style(ui, SURFACE_FLOATING_NAV; blur_radius = 0f0,
                                        tint = th.surface, radius = 24f0))
    hot = 0
    for i in eachindex(DOCK_TOOLS)
        slot = dock_slot(w, h, i, pitch)
        hover = slot.x <= input.mouse_x < slot.x + slot.w && slot.y <= input.mouse_y < slot.y + slot.h
        if hover
            hot = i
            ui_set_cursor!(ui, CURSOR_HAND)
            input.mouse_clicked && (app.selected = i)
        end
        target = hover ? MotionValue(th.accent; scale = 1.32f0, offset = Vec2(0f0, -17f0)) :
                         MotionValue(th.surface_alt; opacity = 0.88f0)
        pose = app.poses[i]
        delay = pose.start.opacity == 0f0 && !hover ? stagger_delay(i) : 0f0
        pose = ui_transition!(ui, pose, target, settings.dock, DOCK_CURVE; delay)
        app.poses[i] = pose
        x = slot.x + slot.w * 0.5f0
        r = motion_rect(Rect(x - side * 0.5f0, cy - side * 0.5f0, side, side), pose.value)
        draw!(list, RoundedRect(r.x, r.y, r.w, r.h, 15f0), Fill(motion_color(pose.value)))
        ink = pose.value.scale > 1.16f0 ? ui.tokens.on_accent : th.text
        draw_icon!(list, DOCK_TOOLS[i][1], r.x + r.w * 0.25f0, r.y + r.h * 0.25f0,
                   r.w * 0.5f0, with_alpha(ink, round(UInt8, pose.value.opacity * 255f0)))
    end
    current = dock_slot(w, h, app.selected, pitch)
    draw!(list, Circle(current.x + pitch * 0.5f0, cy + 42f0, 3f0), Fill(th.accent))
    dock_caption!(list, ui, cx, cy - 130f0, DOCK_TOOLS[app.selected][2], 32f0, th.text, true)
    label = hot == 0 ? "Hover to magnify" : DOCK_TOOLS[hot][2]
    dock_caption!(list, ui, cx, cy + 82f0, label, 18f0, th.text, true)
    hint = settings.reduced ? "Space   /   Enable motion" : "Space   /   Reduce motion"
    dock_caption!(list, ui, cx, cy + 122f0, hint, 15f0, th.text_muted, false)
    end_frame!(ui, list)
    return hot
end
