# Fabrication line simulation. All labels and descriptors are prepared at startup.
const FAB_MENU = widget_id("record-actions")
const FAB_NAMES = ("Plasma etcher", "Coat track", "Ion implanter", "Dry strip", "Wet bench", "Stepper")
const FAB_ICONS = (ICON_GAUGE, ICON_LAYERS, ICON_SETTINGS, ICON_THERM, ICON_PUMP, ICON_GRID)
const FAB_STEPS = ("Etch", "Coat", "Implant", "Strip", "Clean", "Expose")
const FAB_RATES = (84, 62, 28, 95, 43, 76)
const FAB_STATUS = ("Running", "Running", "Service", "Running", "Idle", "Running")
const FAB_LOTS = ("In process", "Queued", "On hold", "In process", "Queued", "In process")

function fab_columns(equipment)
    [TableColumn(equipment ? "Equipment" : "Lot ID"; width = 178f0, weight = 1f0, sortable = false),
     TableColumn("Status"; width = 152f0, sortable = false),
     TableColumn(equipment ? "Current lot" : "Step"; width = 132f0, weight = 0.5f0, sortable = false),
     TableColumn("Wafers"; width = 104f0, mono = true, align = ALIGN_END, sortable = false),
     TableColumn(equipment ? "Utilization" : "Completion"; width = 132f0, weight = 1f0, mono = true, sortable = false),
     TableColumn("Actions"; width = 112f0, align = ALIGN_CENTER, sortable = false)]
end

function fab_rows(equipment, dark)
    green = dark ? rgba(99, 226, 186) : rgba(0, 112, 87)
    amber = dark ? rgba(255, 191, 105) : rgba(155, 82, 6)
    blue = dark ? rgba(141, 188, 255) : rgba(36, 88, 178)
    colors = (green, equipment ? green : blue, amber, green, blue, green)
    rows = TableRow[]
    for bay in 1:4
        equipment && push!(rows, table_group(("Bay A   /   North", "Bay B   /   East",
                                               "Bay C   /   South", "Bay D   /   West")[bay]))
        for i in 1:6
            n = (bay - 1) * 6 + i
            lot = string("LT-", 4820 + n)
            name = equipment ? FAB_NAMES[i] : lot
            sub = equipment ? string("EQ-", 100 + n) : string("Route ", 30 + bay)
            icon = equipment ? FAB_ICONS[i] : ICON_NONE
            status = equipment ? FAB_STATUS[i] : FAB_LOTS[i]
            rate = equipment ? FAB_RATES[i] : FAB_RATES[7-i]
            push!(rows, TableRow([
                TableCell(name; icon, secondary = sub),
                TableCell(status; badge = true, color = colors[i]),
                TableCell(equipment ? lot : FAB_STEPS[i]),
                TableCell(string(25 * mod1(n, 5))),
                TableCell(string(rate, "%"); progress = rate / 100f0, color = equipment ? green : blue),
                TableCell("View"; icon = ICON_MORE, action = FAB_MENU)
            ]))
        end
    end
    return rows
end

mutable struct FabApp
    equipment::RichTable
    lots::RichTable
    dark::Bool
    density::UIDensity
    equipment_menu::Bool
    menu_row::Int
end

function FabApp(dark = false, density = DENSITY_STANDARD)
    tools = RichTable(fab_columns(true), fab_rows(true, dark); sticky_columns = 1)
    lots = RichTable(fab_columns(false), fab_rows(false, dark); sticky_columns = 1)
    return FabApp(tools, lots, dark, density, false, 0)
end

function fab_panel!(ui, app, equipment, w, h)
    t = equipment ? app.equipment : app.lots
    id = widget_id(equipment ? "tools" : "lots")
    begin_card!(ui; padding = Edges(12f0), gap = 10f0, elevation = ELEV_NONE, weight = 1f0)
    begin_hstack!(ui; gap = 10f0, align = ALIGN_CENTER)
    ui_icon!(ui, equipment ? ICON_SETTINGS : ICON_LAYERS; size = 21f0, color = ui.theme.accent)
    ui_label!(ui, equipment ? "Equipment Status" : "Active Lots"; bold = true, size_px = 21f0)
    ui_spacer!(ui; weight = 1f0)
    w >= 560f0 && ui_label!(ui, equipment ? "24 tools   /   4 bays" : "24 lots"; color = ui.theme.text_muted, size_px = 15f0)
    end_container!(ui)
    event = ui_table!(ui, id, t; height = h * 0.5f0, weight = 1f0)
    if event.action == FAB_MENU
        app.equipment_menu = equipment
        app.menu_row = event.row
    end
    end_card!(ui)
end

function fab_menu!(ui, app)
    app.menu_row == 0 && return
    t = app.equipment_menu ? app.equipment : app.lots
    rect = table_cell_rect(t, app.menu_row, 6)
    if rect.w <= 0f0 || rect.h <= 0f0 || !begin_popover!(ui, widget_id("details"), rect, true; width = 244f0, height = 180f0)
        app.menu_row = 0
        return
    end
    cells = t.rows[app.menu_row].cells
    ui_label!(ui, cells[1].text; bold = true)
    ui_label!(ui, cells[1].secondary; color = ui.theme.text_muted)
    if ui_button!(ui, widget_id("select"), "Select record")
        table_select_row!(t.state, app.menu_row)
        app.menu_row = 0
    end
    if ui_button!(ui, widget_id("close"), "Close"; variant = VARIANT_SECONDARY)
        app.menu_row = 0
    end
    end_popover!(ui)
end

function build_fab!(list, app, ui, w, h, metrics)
    reset!(list)
    begin_frame!(ui, Rect(0f0, 0f0, w, h), 0.016f0)
    set_density!(ui, app.density)
    base = app.dark ? dark_theme() : light_theme()
    theme = with_theme(base; bg = app.dark ? rgba(14, 24, 38) : rgba(240, 244, 250),
                       accent = app.dark ? rgba(137, 185, 255) : rgba(33, 88, 191))
    set_theme!(ui, scale_theme(theme, ui.ui_scale))
    begin_page!(ui, widget_id("fab-page"); gap = 14f0, padding = Edges(w < 600f0 ? 10f0 : 24f0),
                limits = SizeLimits(; max_width = 1540f0))
    begin_hstack!(ui; gap = 12f0, align = ALIGN_CENTER)
    ui_icon!(ui, ICON_GRID; size = 27f0, color = ui.theme.accent)
    ui_label!(ui, "Fab operations"; size_px = 26f0, bold = true)
    ui_spacer!(ui; weight = 1f0)
    if w > 640f0
        ui_label!(ui, "Line 03"; size_px = 16f0, color = ui.theme.text_muted)
        ui_badge!(ui, "Simulation"; variant = VARIANT_SUBTLE)
    end
    end_container!(ui)
    fab_panel!(ui, app, true, w, h)
    fab_panel!(ui, app, false, w, h)
    end_page!(ui)
    fab_menu!(ui, app)
    end_frame!(ui, list)
    return nothing
end
