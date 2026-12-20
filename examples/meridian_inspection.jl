using Strata
include("meridian/dashboard.jl")

mutable struct Inspection
    sites::Vector{String}
    results::Vector{String}
    site::Int32
    result::Int32
    lo::Float32
    hi::Float32
    notes::CodeBuffer
    name::TextBuffer
    checked::Bool
    dark::Bool
end

Inspection() = Inspection(collect(SITES[2:end]), ["Pass", "Review", "Hold"],
                          Int32(2), Int32(2), 30f0, 85f0, CodeBuffer(""), TextBuffer(), false, false)
const PERCENT = [string(n, "%") for n in 0:100]

function inspection_details!(ui, app, w, width)
    begin_card!(ui; padding = Edges(16f0), gap = 10f0, elevation = ELEV_NONE)
    begin_field!(ui, "Inspector")
    ui_text_input!(ui, widget_id("name"), app.name; placeholder = "Full name")
    end_field!(ui; hint = "Use your full name.", message_width = width,
               error = app.checked && app.name.len == 0 ? "Enter your name to sign this inspection." : "")
    ui_label!(ui, "Solar site"; bold = true)
    app.site = ui_dropdown!(ui, widget_id("site"), app.site, app.sites)
    ui_label!(ui, "Inspection result"; bold = true)
    app.result = ui_radio_group!(ui, widget_id("result"), app.results, app.result; horizontal = w > 420f0)
    begin_hstack!(ui; gap = 6f0, align = ALIGN_CENTER)
    ui_label!(ui, "Output range"; bold = true)
    ui_spacer!(ui; weight = 1f0)
    ui_label!(ui, PERCENT[1 + round(Int, app.lo)]; color = ui.theme.accent)
    ui_label!(ui, "to"; color = ui.theme.text_muted, size_px = 14f0)
    ui_label!(ui, PERCENT[1 + round(Int, app.hi)]; color = ui.theme.accent)
    end_container!(ui)
    app.lo, app.hi = ui_range_slider!(ui, widget_id("range"), app.lo, app.hi, 0f0, 100f0;
                                     step = 5f0, ticks = Int32(11))
    end_card!(ui)
    return nothing
end

function inspection_footer!(ui, app)
    begin_hstack!(ui; align = ALIGN_CENTER, gap = 8f0)
    if ui_icon_button!(ui, widget_id("theme"), app.dark ? ICON_SUN : ICON_MOON; variant = VARIANT_OUTLINE)
        app.dark = !app.dark
        Strata.ui_request_frame!(ui)
    end
    ui_spacer!(ui; weight = 1f0)
    if ui_button!(ui, widget_id("reset"), "Reset sample"; variant = VARIANT_SECONDARY)
        app.site, app.result = Int32(2), Int32(2)
        app.lo, app.hi = 30f0, 85f0
        code_buffer_set!(app.notes, "")
        text_buffer_select_all!(app.name)
        text_buffer_delete_selection!(app.name)
        app.checked = false
        Strata.ui_request_frame!(ui)
    end
    end_container!(ui)
    ui_label!(ui, "Sample only. Changes stay in this window."; size_px = 14f0, color = ui.theme.text_muted)
    return nothing
end

function draw_inspection!(list, app, ui, w, h, metrics)
    reset!(list)
    begin_frame!(ui, Rect(0f0, 0f0, w, h), 0.016f0)
    set_theme!(ui, scale_theme(meridian_theme(app.dark), ui.ui_scale))
    begin_page!(ui, widget_id("page"); gap = 14f0, padding = Edges(18f0),
                limits = SizeLimits(; max_width = 740f0))
    begin_hstack!(ui; align = ALIGN_CENTER, gap = 10f0)
    ui_icon!(ui, ICON_SUN; size = 28f0, color = rgba(238, 157, 36))
    w >= 360f0 && ui_label!(ui, "Meridian"; size_px = 22f0, bold = true)
    submit = ui_button!(ui, widget_id("submit"), "Check form")
    app.checked |= submit
    ui_spacer!(ui; weight = 1f0)
    end_container!(ui)
    ui_separator!(ui)

    begin_scroll!(ui, widget_id("body"); gap = 12f0, padding = Edges(10f0))
    ui_label!(ui, "Site inspection"; size_px = 28f0, bold = true)
    complete = app.checked && app.name.len > 0 && app.notes.len > 0
    ui_label!(ui, complete ? "All fields complete" : "Press F9 to toggle performance stats.";
              size_px = 15f0, color = complete ? ui.theme.success : ui.theme.text_muted)

    width = clamp(w - 120f0, 100f0, 620f0)
    inspection_details!(ui, app, w, width)
    begin_card!(ui; padding = Edges(16f0), gap = 10f0, elevation = ELEV_NONE)
    begin_field!(ui, "Field notes")
    ui_text_area!(ui, widget_id("notes"), app.notes; height = 160f0, placeholder = "Add your observations")
    end_field!(ui; hint = "Enter adds a line. Ctrl + Z undoes an edit.", message_width = width,
               error = app.checked && app.notes.len == 0 ? "Add an observation from the site visit." : "")
    end_card!(ui)
    inspection_footer!(ui, app)
    end_scroll!(ui)
    end_page!(ui)
    submit && focus_first_invalid!(ui)
    end_frame!(ui, list)
    return nothing
end

function (@main)(args::Vector{String})::Cint
    config = AppConfig(title = "Meridian | Site inspection", width = 680, height = 680,
                       backend = BACKEND_GL, idle_wait = true)
    return run_app!(Inspection(), draw_inspection!; config, args)
end
