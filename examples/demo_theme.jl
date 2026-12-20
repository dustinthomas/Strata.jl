# Desktop instruments use logical window dimensions. A monitor change alone
# must never change control density or apply the drawable scale to text twice.
function demo_theme!(ui::UIContext, base::Theme, w::Float32, h::Float32, zoom::Float32 = 1f0)
    density = w < 1120f0 || h < 720f0 ? DENSITY_COMPACT :
              w >= 1800f0 && h >= 1080f0 ? DENSITY_COMFORTABLE : DENSITY_STANDARD
    set_density!(ui, density)
    set_theme!(ui, scale_theme(base, ui.ui_scale * zoom))
    return nothing
end
