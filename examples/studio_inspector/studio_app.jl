# Strata Studio / Inspector — Phase B Flagship Desktop Showcase (M7-S5 + M8-S5)
# Demonstrates Milestones 7 & 8 together at 0 B/frame & juliac --trim=safe:
#   - Binary Split-Tree `DockSpace` (tabs, drag-to-dock, divider resize, close/reopen, Pop-Out/Re-Dock)
#   - Multi-Window OS Shell (`WindowManager` secondary OS windows sharing OpenGL 3.3 + SDF atlas)
#   - Cross-Platform Modal `ui_file_dialog!` + INI Dock Layout Persistence (`SettingsStore`)
#   - Tree Explorer, Form Inspector, Scoped `push_style!`, Grid, ComboBox, HSV ColorPicker,
#     Ctrl+K Command Palette, and Virtualized Multi-Line `ui_code_editor!`

using Strata

const PANE_EXPLORER  = widget_id("pane_explorer")
const PANE_EDITOR    = widget_id("pane_editor")
const PANE_PREVIEW   = widget_id("pane_preview")
const PANE_INSPECTOR = widget_id("pane_inspector")

mutable struct StudioInspectorAppState
    light_mode::Bool
    show_line_numbers::Bool
    active_file::Int32 # 1 = theme.jl, 2 = studio.ini, 3 = preview_cards
    code_jl::CodeBuffer
    code_ini::CodeBuffer
    combo_st::ComboBoxState
    combo_sel::Int32
    combo_opts::Vector{String}
    cp_st::ColorPickerState
    accent_color::ColorRGBA
    radius_px::Float32
    name_tb::TextBuffer
    pal_st::CommandPaletteState
    pal_items::Vector{CommandItem}
    toasts::ToastQueue
    dock::DockSpace
    file_dlg::FileDialogState
    settings::SettingsStore
    layout_path::String
    redock_req_id::WidgetID
    status_msg::String
    default_metrics::AppMetrics
    workspace_mode::Int32
    ws_labels::Vector{String}
    design_scene::DesignScene
    design_code_buf::CodeBuffer
    design_code_rev::UInt64
    sgui_path::String
    dev_client::DevClient
    attach_host_tb::TextBuffer
    attach_port_tb::TextBuffer
    attach_tok_tb::TextBuffer
    attach_grid_on::Bool
    attach_rulers_on::Bool
end

const _STUDIO_SAMPLE_JL = """# Strata Scoped Style & Layout Example
function render_card(ui, accent)
    push_style!(ui; accent = accent, radius_sm = 6.0f0)
    clicked = ui_button!(ui, widget_id("btn"), "Apply")
    pop_style!(ui)
    return clicked
end"""

const _STUDIO_SAMPLE_INI = """[studio]
theme = Cobalt Dark
line_numbers = true
radius_px = 6.0

[editor]
syntax = julia
tab_width = 4"""

function _studio_reset_dock!(ds::DockSpace)::Nothing
    empty_ds = DockSpace()
    if length(ds.nodes) < length(empty_ds.nodes)
        resize!(ds.nodes, length(empty_ds.nodes))
    end
    @inbounds for i in 1:length(ds.nodes)
        ds.nodes[i] = i <= length(empty_ds.nodes) ? empty_ds.nodes[i] : Strata._empty_dock_node()
    end
    ds.node_count = empty_ds.node_count
    ds.root_idx = empty_ds.root_idx
    ds.pane_count = Int32(0)
    ds.dragging_split = Int32(0)
    ds.dragging_pane = Int32(0)
    ds.drag_active = false
    ds.hover_node = Int32(0)
    ds.hover_zone = DOCK_NONE
    ds.popout_req_id = WIDGET_ID_NONE
    ds.redock_req_id = WIDGET_ID_NONE

    n_ed = dock_add_pane!(ds, PANE_EDITOR, "Code Editor")
    dock_add_pane!(ds, PANE_EXPLORER, "Explorer"; target_node = n_ed, zone = DOCK_LEFT, ratio = 0.21f0)
    dock_add_pane!(ds, PANE_INSPECTOR, "Inspector"; target_node = n_ed, zone = DOCK_RIGHT, ratio = 0.68f0)
    dock_add_pane!(ds, PANE_PREVIEW, "Live Preview"; target_node = n_ed, zone = DOCK_BOTTOM, ratio = 0.62f0)
    return nothing
end

function StudioInspectorAppState()
    items = CommandItem[
        CommandItem(Int32(1), "Toggle Light / Dark Theme", "View", "Ctrl+T"),
        CommandItem(Int32(2), "Toggle Line Numbers", "Editor", ""),
        CommandItem(Int32(3), "Open src/theme.jl", "File", ""),
        CommandItem(Int32(4), "Open config/studio.ini", "File", ""),
        CommandItem(Int32(5), "Open Component Grid Preview", "View", ""),
        CommandItem(Int32(6), "Reset Accent Color", "Style", "Ctrl+R"),
        CommandItem(Int32(7), "Open File Dialog...", "File", "Ctrl+O"),
        CommandItem(Int32(8), "Save Dock Layout", "Layout", ""),
        CommandItem(Int32(9), "Load Dock Layout", "Layout", ""),
        CommandItem(Int32(10), "Reset Dock Layout", "Layout", ""),
        CommandItem(Int32(11), "Pop Out Inspector", "Window", ""),
        CommandItem(Int32(13), "Switch to IDE Workspace", "Workspace", ""),
        CommandItem(Int32(14), "Switch to Visual Designer", "Workspace", ""),
        CommandItem(Int32(15), "Switch to Live Attach", "Workspace", "")
    ]
    ds = DockSpace()
    _studio_reset_dock!(ds)
    lpath = platform_temp_dir() * "/strata_studio_layout.ini"
    dsc = DesignScene("studio_dashboard"; grid_px = 16.0f0)
    p_id = design_add_node!(dsc, Int32(1), DW_PANEL, "ctrl_panel", "Vacuum Controls"; weight = 0.45f0)
    design_add_node!(dsc, p_id, DW_SLIDER, "setpoint", "Setpoint"; min_val = 0.0f0, max_val = 100.0f0, default_val = 42.0f0, w = 220.0f0)
    design_add_node!(dsc, p_id, DW_CHECKBOX, "interlock", "Interlock Armed"; default_val = 1.0f0)
    design_add_node!(dsc, p_id, DW_BUTTON, "ignite", "Start Pump"; w = 150.0f0, h = 32.0f0)
    fc_id = design_add_node!(dsc, Int32(1), DW_FREE_CANVAS, "pid_cvs", "P&ID Canvas"; w = 440.0f0, h = 230.0f0, weight = 0.55f0)
    g_id = design_add_node!(dsc, fc_id, DW_GAUGE, "ch_gauge", "Chamber"; place = PLACE_FREE, rel_x = 24.0f0, rel_y = 20.0f0, w = 170.0f0, h = 132.0f0)
    design_add_node!(dsc, fc_id, DW_LED, "pump_led", "Pump Ready"; place = PLACE_FREE, rel_x = 220.0f0, rel_y = 32.0f0, w = 150.0f0, h = 28.0f0)
    dsc.selected_id = g_id
    d_cb = CodeBuffer(""; capacity = 32768)
    design_generate_julia!(d_cb, dsc)
    sg_path = platform_temp_dir() * "/strata_studio_scene.sgui"
    return StudioInspectorAppState(
        false, true, Int32(1),
        CodeBuffer(_STUDIO_SAMPLE_JL; capacity = 8192),
        CodeBuffer(_STUDIO_SAMPLE_INI; capacity = 8192),
        ComboBoxState(), Int32(1), ["Cobalt Dark", "Slate Light", "Emerald Lab", "Amber Controls"],
        ColorPickerState(rgba(59, 130, 246)), rgba(59, 130, 246), 6.0f0,
        TextBuffer("Strata Studio"),
        CommandPaletteState(), items, ToastQueue(6),
        ds, FileDialogState(), SettingsStore(), lpath, WIDGET_ID_NONE,
        "Ready (Ctrl+K for Command Palette)", AppMetrics(),
        Int32(1), ["IDE", "Design", "Attach"],
        dsc, d_cb, dsc.revision, sg_path,
        DevClient(), TextBuffer("127.0.0.1"), TextBuffer("9449"), TextBuffer("0"),
        true, true
    )
end

function _studio_emerald_theme()::Theme
    return Theme(
        rgba(6, 20, 17),         # bg
        rgba(14, 38, 33, 242),   # surface
        rgba(9, 27, 23, 248),    # surface_alt
        rgba(34, 94, 79, 255),   # border
        rgba(52, 211, 153, 230), # border_focus
        rgba(16, 185, 129, 240), # accent
        rgba(52, 211, 153, 255), # accent_hover
        rgba(5, 150, 105, 255),  # accent_active
        rgba(20, 184, 166, 240), # accent_alt
        rgba(45, 212, 191, 255), # accent_alt_hover
        rgba(13, 148, 136, 255), # accent_alt_active
        rgba(236, 253, 245),     # text
        rgba(134, 181, 166),     # text_muted
        rgba(74, 222, 128),      # success
        rgba(250, 204, 21),      # warning
        rgba(248, 113, 113),     # danger
        6.0f0,                   # radius_sm
        12.0f0,                  # radius_md
        1.5f0,                   # border_width
        16.0f0,                  # font_sm
        19.0f0,                  # font_md
        28.0f0,                  # font_lg
        40.0f0                   # panel_header_h
    )
end

function _studio_amber_theme()::Theme
    return Theme(
        rgba(20, 15, 10),        # bg
        rgba(38, 29, 20, 242),   # surface
        rgba(28, 21, 14, 248),   # surface_alt
        rgba(110, 82, 46, 255),  # border
        rgba(251, 191, 36, 235), # border_focus
        rgba(217, 119, 6, 240),  # accent
        rgba(245, 158, 11, 255), # accent_hover
        rgba(180, 83, 9, 255),   # accent_active
        rgba(234, 88, 12, 240),  # accent_alt
        rgba(249, 115, 22, 255), # accent_alt_hover
        rgba(194, 65, 12, 255),  # accent_alt_active
        rgba(254, 249, 235),     # text
        rgba(186, 162, 132),     # text_muted
        rgba(74, 222, 128),      # success
        rgba(251, 191, 36),      # warning
        rgba(248, 113, 113),     # danger
        6.0f0,                   # radius_sm
        12.0f0,                  # radius_md
        1.5f0,                   # border_width
        16.0f0,                  # font_sm
        19.0f0,                  # font_md
        28.0f0,                  # font_lg
        40.0f0                   # panel_header_h
    )
end

@inline function _studio_preset_theme(preset::Int32, light_mode::Bool)::Theme
    light_mode && return light_theme()
    preset == Int32(3) && return _studio_emerald_theme()
    preset == Int32(4) && return _studio_amber_theme()
    return dark_theme()
end

@inline function _studio_with_radius(th::Theme, r::Float32)::Theme
    return Theme(
        th.bg, th.surface, th.surface_alt, th.border, th.border_focus,
        th.accent, th.accent_hover, th.accent_active,
        th.accent_alt, th.accent_alt_hover, th.accent_alt_active,
        th.text, th.text_muted, th.success, th.warning, th.danger,
        r, min(r * 2.0f0, 24.0f0),
        th.border_width, th.font_sm, th.font_md, th.font_lg, th.panel_header_h
    )
end

@inline function _studio_preset_accent(preset::Int32)::ColorRGBA
    preset == Int32(2) && return rgba(37, 99, 235)
    preset == Int32(3) && return rgba(16, 185, 129)
    preset == Int32(4) && return rgba(245, 158, 11)
    return rgba(59, 130, 246)
end

function _studio_set_accent!(app::StudioInspectorAppState, col::ColorRGBA)::Nothing
    h, s, v = rgba_to_hsv(col)
    app.cp_st.h = h
    app.cp_st.s = s
    app.cp_st.v = v
    app.cp_st.alpha = 0xff
    app.accent_color = col
    return nothing
end

function _studio_apply_preset!(app::StudioInspectorAppState, preset::Int32)::Nothing
    app.combo_sel = preset
    app.light_mode = (preset == Int32(2))
    _studio_set_accent!(app, _studio_preset_accent(preset))
    app.status_msg = if preset == Int32(2)
        "Preset: Slate Light"
    elseif preset == Int32(3)
        "Preset: Emerald Lab"
    elseif preset == Int32(4)
        "Preset: Amber Controls"
    else
        "Preset: Cobalt Dark"
    end
    push_toast!(app.toasts, app.status_msg; severity = TOAST_INFO)
    return nothing
end

function _studio_read_file_text(path::String)::String
    isempty(path) && return ""
    fp = ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), path, "rb")
    fp == C_NULL && return ""
    ccall(:fseek, Cint, (Ptr{Cvoid}, Clong, Cint), fp, Clong(0), Cint(2))
    sz = Int(ccall(:ftell, Clong, (Ptr{Cvoid},), fp))
    ccall(:fseek, Cint, (Ptr{Cvoid}, Clong, Cint), fp, Clong(0), Cint(0))
    if sz <= 0 || sz > 262_144
        ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
        return ""
    end
    buf = Vector{UInt8}(undef, sz)
    nread = Int(GC.@preserve buf ccall(:fread, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}),
                                        pointer(buf), Csize_t(1), Csize_t(sz), fp))
    ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
    nread <= 0 && return ""
    nread < sz && resize!(buf, nread)
    return String(buf)
end

function _studio_exec_cmd!(app::StudioInspectorAppState, cmd_id::Int32)::Nothing
    if cmd_id == Int32(1)
        app.light_mode = !app.light_mode
        app.combo_sel = app.light_mode ? Int32(2) : Int32(1)
        _studio_set_accent!(app, _studio_preset_accent(app.combo_sel))
        app.status_msg = app.light_mode ? "Switched to Light Theme" : "Switched to Dark Theme"
    elseif cmd_id == Int32(2)
        app.show_line_numbers = !app.show_line_numbers
        app.status_msg = app.show_line_numbers ? "Line numbers enabled" : "Line numbers hidden"
    elseif cmd_id == Int32(3)
        app.active_file = Int32(1)
        app.status_msg = "Opened src/theme.jl"
    elseif cmd_id == Int32(4)
        app.active_file = Int32(2)
        app.status_msg = "Opened config/studio.ini"
    elseif cmd_id == Int32(5)
        app.active_file = Int32(3)
        app.status_msg = "Opened Component Grid Preview"
    elseif cmd_id == Int32(6)
        _studio_set_accent!(app, _studio_preset_accent(app.combo_sel))
        app.radius_px = 6.0f0
        app.status_msg = "Reset accent color & radius"
    elseif cmd_id == Int32(7)
        open_file_dialog!(app.file_dlg; mode = FILE_DIALOG_OPEN, title = "Open Source File", start_dir = ".", filter_ext = "")
        file_dialog_scan_dir!(app.file_dlg)
        app.status_msg = "Opened File Dialog"
    elseif cmd_id == Int32(8)
        save_dock_layout!(app.settings, app.dock)
        settings_save(app.settings, app.layout_path)
        app.status_msg = "Saved dock layout"
    elseif cmd_id == Int32(9)
        ok = settings_load!(app.settings, app.layout_path) && load_dock_layout!(app.settings, app.dock)
        app.status_msg = ok ? "Loaded dock layout" : "No saved layout found"
    elseif cmd_id == Int32(10)
        _studio_reset_dock!(app.dock)
        app.status_msg = "Reset dock layout"
    elseif cmd_id == Int32(11)
        app.dock.popout_req_id = PANE_INSPECTOR
        app.status_msg = "Popped out Inspector"
    elseif cmd_id == Int32(12)
        for pi in Int32(1):app.dock.pane_count
            p = @inbounds app.dock.panes[pi]
            (!p.open && !p.floating) && dock_reopen_pane!(app.dock, pi)
        end
        app.status_msg = "Restored closed panes"
    elseif cmd_id == Int32(13)
        app.workspace_mode = Int32(1)
        app.status_msg = "Workspace: IDE"
    elseif cmd_id == Int32(14)
        app.workspace_mode = Int32(2)
        app.status_msg = "Workspace: Visual Designer"
    elseif cmd_id == Int32(15)
        app.workspace_mode = Int32(3)
        app.status_msg = "Workspace: Live Attach"
    else
        return nothing
    end
    push_toast!(app.toasts, app.status_msg; severity = TOAST_INFO)
    return nothing
end

function _studio_menu_and_shortcuts!(app::StudioInspectorAppState, ui::UIContext, metrics::AppMetrics)::Nothing
    begin_menu_bar!(ui)
    if begin_menu!(ui, widget_id("st_m_file"), "File"; width = 200.0f0)
        ui_menu_item!(ui, widget_id("st_mi_open"), "Open File..."; shortcut = "Ctrl+O") && _studio_exec_cmd!(app, Int32(7))
        ui_menu_item!(ui, widget_id("st_mi_jl"), "src/theme.jl") && _studio_exec_cmd!(app, Int32(3))
        ui_menu_item!(ui, widget_id("st_mi_ini"), "config/studio.ini") && _studio_exec_cmd!(app, Int32(4))
        ui_menu_item!(ui, widget_id("st_mi_savelay"), "Save Dock Layout") && _studio_exec_cmd!(app, Int32(8))
        ui_menu_item!(ui, widget_id("st_mi_loadlay"), "Load Dock Layout") && _studio_exec_cmd!(app, Int32(9))
        ui_menu_item!(ui, widget_id("st_mi_rstlay"), "Reset Dock Layout") && _studio_exec_cmd!(app, Int32(10))
        ui_menu_item!(ui, widget_id("st_mi_quit"), "Quit") && (ui.input.quit = true)
        end_menu!(ui)
    end
    if begin_menu!(ui, widget_id("st_m_view"), "View"; width = 220.0f0)
        ui_menu_item!(ui, widget_id("st_mi_th"), "Toggle Theme"; shortcut = "Ctrl+T") && _studio_exec_cmd!(app, Int32(1))
        ui_menu_item!(ui, widget_id("st_mi_ln"), "Toggle Line Numbers") && _studio_exec_cmd!(app, Int32(2))
        ui_menu_item!(ui, widget_id("st_mi_rstp"), "Restore Closed Panes") && _studio_exec_cmd!(app, Int32(12))
        ui_menu_item!(ui, widget_id("st_mi_pop"), "Pop Out Inspector") && _studio_exec_cmd!(app, Int32(11))
        ui_menu_item!(ui, widget_id("st_mi_pal"), "Command Palette"; shortcut = "Ctrl+K") && open_command_palette!(app.pal_st)
        end_menu!(ui)
    end
    ui_spacer!(ui; weight = 0.0f0, min_px = 10.0f0)
    new_ws = ui_segmented!(ui, widget_id("st_ws_mode"), app.ws_labels, app.workspace_mode; height = 26.0f0)
    if new_ws != app.workspace_mode
        app.workspace_mode = new_ws
        app.status_msg = new_ws == Int32(1) ? "Workspace: IDE" : (new_ws == Int32(2) ? "Workspace: Visual Designer" : "Workspace: Live Attach")
    end
    ui_spacer!(ui; weight = 1.0f0)
    ui_label!(ui, "Strata Studio"; size_px = 13.5f0, color = ui.theme.text_muted, bold = true)
    ui_spacer!(ui; weight = 0.0f0, min_px = 12.0f0)
    ui_app_metrics!(ui, metrics; size_px = 13.5f0)
    end_menu_bar!(ui)

    shortcut_pressed(ui, KEY_K, MOD_CTRL) && open_command_palette!(app.pal_st)
    shortcut_pressed(ui, KEY_O, MOD_CTRL) && _studio_exec_cmd!(app, Int32(7))
    shortcut_pressed(ui, KEY_T, MOD_CTRL) && _studio_exec_cmd!(app, Int32(1))
    shortcut_pressed(ui, KEY_R, MOD_CTRL) && _studio_exec_cmd!(app, Int32(6))
    return nothing
end

function _studio_pane_explorer!(app::StudioInspectorAppState, ui::UIContext)::Nothing
    op_ws, _ = begin_tree_node!(ui, widget_id("tr_ws"), "Workspace"; default_open = true, icon = ICON_FOLDER)
    if op_ws
        op_src, _ = begin_tree_node!(ui, widget_id("tr_src"), "src"; default_open = true, icon = ICON_FOLDER)
        if op_src
            ui_tree_leaf!(ui, widget_id("tr_jl"), "theme.jl"; selected = app.active_file == Int32(1), icon = ICON_SETTINGS) && _studio_exec_cmd!(app, Int32(3))
            end_tree_node!(ui)
        end
        op_cfg, _ = begin_tree_node!(ui, widget_id("tr_cfg"), "config"; default_open = true, icon = ICON_FOLDER)
        if op_cfg
            ui_tree_leaf!(ui, widget_id("tr_ini"), "studio.ini"; selected = app.active_file == Int32(2), icon = ICON_SETTINGS) && _studio_exec_cmd!(app, Int32(4))
            end_tree_node!(ui)
        end
        ui_tree_leaf!(ui, widget_id("tr_grid"), "Component Grid"; selected = app.active_file == Int32(3), icon = ICON_GAUGE) && _studio_exec_cmd!(app, Int32(5))
        end_tree_node!(ui)
    end
    ui_spacer!(ui; weight = 1.0f0)
    ui_separator!(ui; label = "Tools")
    ui_badge!(ui, "UNDO / FIND READY"; color = ui.theme.accent)
    if ui_button!(ui, widget_id("st_pal_btn"), "Palette (Ctrl+K)"; height = 30.0f0)
        open_command_palette!(app.pal_st)
    end
    return nothing
end

function _studio_pane_editor!(app::StudioInspectorAppState, ui::UIContext)::Nothing
    th = ui.theme
    if app.active_file == Int32(1)
        ui_code_editor!(ui, widget_id("st_ed_jl"), app.code_jl; syntax = SYNTAX_JULIA,
                        show_line_numbers = app.show_line_numbers, weight = 1.0f0)
    elseif app.active_file == Int32(2)
        ui_code_editor!(ui, widget_id("st_ed_ini"), app.code_ini; syntax = SYNTAX_INI,
                        show_line_numbers = app.show_line_numbers, weight = 1.0f0)
    else
        ui_label!(ui, "Scoped Style Grid Preview"; size_px = 14.0f0, color = th.text, bold = true)
    end
    return nothing
end

function _studio_pane_preview!(app::StudioInspectorAppState, ui::UIContext)::Nothing
    th = ui.theme
    push_style!(ui; accent = app.accent_color, accent_hover = app.accent_color,
                radius_sm = app.radius_px, radius_md = min(app.radius_px * 2.0f0, 24.0f0))
    begin_grid!(ui, 3; gap = 8.0f0, row_height = 34.0f0)
    if ui_button!(ui, widget_id("pv_b1"), "Primary Action")
        push_toast!(app.toasts, "Primary Action clicked"; severity = TOAST_SUCCESS)
    end
    push_style!(ui; accent = th.danger, accent_hover = th.danger)
    if ui_button!(ui, widget_id("pv_b2"), "Danger Action")
        push_toast!(app.toasts, "Danger Action clicked"; severity = TOAST_WARN)
    end
    pop_style!(ui)
    push_style!(ui; accent = th.success, accent_hover = th.success)
    ui_button!(ui, widget_id("pv_b3"), "Verify")
    pop_style!(ui)
    ui_progress!(ui, 0.72f0; fill_color = app.accent_color)
    ui_label!(ui, app.combo_opts[app.combo_sel]; size_px = 13.0f0, color = th.text)
    ui_led!(ui, "Theme Synced", STATUS_OK)
    end_container!(ui)
    pop_style!(ui)
    return nothing
end

function _studio_pane_inspector!(app::StudioInspectorAppState, ui::UIContext)::Nothing
    th = ui.theme
    begin_form!(ui; label_width = 96.0f0, gap = 8.0f0)
    begin_form_row!(ui, "Project")
    ui_text_input!(ui, widget_id("in_name"), app.name_tb; weight = 1.0f0)
    end_form_row!(ui)
    begin_form_row!(ui, "Preset")
    new_sel = ui_combobox!(ui, widget_id("in_combo"), app.combo_st, app.combo_opts, app.combo_sel; weight = 1.0f0)
    if new_sel != app.combo_sel
        _studio_apply_preset!(app, new_sel)
    end
    end_form_row!(ui)
    begin_form_row!(ui, "Radius")
    app.radius_px = ui_slider!(ui, widget_id("in_rad"), "px", app.radius_px, 0.0f0, 16.0f0; weight = 1.0f0)
    end_form_row!(ui)
    end_form!(ui)

    ui_label!(ui, "Accent Color (HSV)"; size_px = 12.0f0, color = th.text_muted, bold = true)
    col, cp_chg = ui_color_picker!(ui, widget_id("in_cp"), app.cp_st; width = 220.0f0, height = 165.0f0)
    cp_chg && (app.accent_color = col)
    ui_spacer!(ui; weight = 1.0f0)
    return nothing
end

function _studio_tb_parse_u64(tb::TextBuffer, default_val::UInt64)::UInt64
    n = Int(tb.len)
    n <= 0 && return default_val
    v = UInt64(0)
    digits = 0
    @inbounds for i in 1:n
        b = tb.bytes[i]
        if b >= UInt8('0') && b <= UInt8('9')
            v = v * UInt64(10) + UInt64(b - UInt8('0'))
            digits += 1
        end
    end
    return digits > 0 ? v : default_val
end

function _studio_node_kind_label(k::Strata.NodeKind)::String
    k == Strata.NODE_PANEL && return "Panel"
    k == Strata.NODE_VSTACK && return "VStack"
    k == Strata.NODE_HSTACK && return "HStack"
    k == Strata.NODE_ZSTACK && return "ZStack"
    k == Strata.NODE_BUTTON && return "Button"
    k == Strata.NODE_LABEL && return "Label"
    k == Strata.NODE_SLIDER && return "Slider"
    k == Strata.NODE_CHECKBOX && return "Checkbox"
    k == Strata.NODE_TOGGLE && return "Toggle"
    k == Strata.NODE_GAUGE && return "Gauge"
    k == Strata.NODE_PLOT && return "Plot"
    k == Strata.NODE_SPINBOX && return "SpinBox"
    k == Strata.NODE_SEGMENTED && return "Segmented"
    k == Strata.NODE_BAR && return "Bar"
    k == Strata.NODE_FREE_CANVAS && return "FreeCanvas"
    k == Strata.NODE_FREE_ITEM && return "FreeItem"
    k == Strata.NODE_LED && return "LED"
    k == Strata.NODE_PROGRESS && return "Progress"
    return "Widget"
end

function _studio_design_parent(sc::DesignScene)::Int32
    sidx = design_find_node(sc, sc.selected_id)
    if sidx > Int32(0)
        nd = @inbounds sc.nodes[sidx]
        if nd.kind == DW_PANEL || nd.kind == DW_VSTACK || nd.kind == DW_HSTACK || nd.kind == DW_GRID || nd.kind == DW_FREE_CANVAS
            return nd.id
        end
        return nd.parent_id > Int32(0) ? nd.parent_id : Int32(1)
    end
    return Int32(1)
end

function _studio_design_add!(app::StudioInspectorAppState, kind::DesignWidgetKind, base_name::String, label::String;
                             w::Float32 = 160.0f0, h::Float32 = 34.0f0)::Nothing
    sc = app.design_scene
    pid = _studio_design_parent(sc)
    pidx = design_find_node(sc, pid)
    is_free = pidx > Int32(0) && (@inbounds sc.nodes[pidx].kind) == DW_FREE_CANVAS
    nid = design_add_node!(sc, pid, kind, base_name, label;
                           place = is_free ? PLACE_FREE : PLACE_FLOW,
                           rel_x = is_free ? 24.0f0 : 0.0f0,
                           rel_y = is_free ? 24.0f0 : 0.0f0,
                           w = w, h = h)
    nid > Int32(0) && (sc.selected_id = nid)
    return nothing
end

function _studio_workspace_designer!(list::DrawList, app::StudioInspectorAppState, ui::UIContext)::Nothing
    th = ui.theme
    sc = app.design_scene
    if sc.revision != app.design_code_rev
        design_generate_julia!(app.design_code_buf, sc)
        app.design_code_rev = sc.revision
    end

    begin_hstack!(ui; gap = 6.0f0, height = 32.0f0, align = ALIGN_CENTER)
    if ui_button!(ui, widget_id("ds_mode"), sc.play_mode ? "Mode: Play" : "Mode: Edit"; min_w = 104.0f0, height = 28.0f0)
        sc.play_mode = !sc.play_mode
    end
    if ui_button!(ui, widget_id("ds_undo"), "Undo"; min_w = 64.0f0, height = 28.0f0)
        design_undo!(sc)
    end
    if ui_button!(ui, widget_id("ds_redo"), "Redo"; min_w = 64.0f0, height = 28.0f0)
        design_redo!(sc)
    end
    sc.snap_grid = ui_checkbox!(ui, widget_id("ds_snap"), "Snap 16px", sc.snap_grid; height = 24.0f0)
    if ui_button!(ui, widget_id("ds_save"), "Save .sgui"; min_w = 92.0f0, height = 28.0f0)
        ok = sgui_save_file(app.sgui_path, sc)
        app.status_msg = ok ? "Saved .sgui scene" : "Save .sgui failed"
        push_toast!(app.toasts, app.status_msg; severity = ok ? TOAST_SUCCESS : TOAST_ERROR)
    end
    if ui_button!(ui, widget_id("ds_load"), "Load .sgui"; min_w = 92.0f0, height = 28.0f0)
        ok = sgui_load_file!(sc, app.sgui_path)
        app.status_msg = ok ? "Loaded .sgui scene" : "No .sgui file found"
        push_toast!(app.toasts, app.status_msg; severity = ok ? TOAST_INFO : TOAST_WARN)
    end
    if app.dev_client.authenticated
        if ui_button!(ui, widget_id("ds_push"), "Push Target"; min_w = 104.0f0, height = 28.0f0)
            dev_client_sync_scene!(app.dev_client, sc)
            app.status_msg = "Pushed DesignScene to target"
            push_toast!(app.toasts, app.status_msg; severity = TOAST_SUCCESS)
        end
        if ui_button!(ui, widget_id("ds_clr_tgt"), "Clear Target"; min_w = 104.0f0, height = 28.0f0)
            dev_client_sync_scene!(app.dev_client, DesignScene("empty"))
            app.status_msg = "Cleared target dev_slot!"
            push_toast!(app.toasts, app.status_msg; severity = TOAST_INFO)
        end
    end
    ui_spacer!(ui; weight = 1.0f0)
    ui_metric!(ui, "Nodes:", Float32(length(sc.nodes)); is_int = true, size_px = 12.0f0, label_color = th.text_muted, value_color = th.accent_hover)
    end_container!(ui)

    begin_split!(ui, widget_id("st_ds_split_l"); vertical = false, default_ratio = 0.16f0, min_px = 140.0f0, weight = 1.0f0)
    begin_panel!(ui, "Palette"; weight = 1.0f0, padding = Edges(8.0f0), gap = 6.0f0)
    ui_button!(ui, widget_id("dp_pan"), "+ Panel"; height = 28.0f0) && _studio_design_add!(app, DW_PANEL, "panel", "Group"; w = 220.0f0, h = 140.0f0)
    ui_button!(ui, widget_id("dp_btn"), "+ Button"; height = 28.0f0) && _studio_design_add!(app, DW_BUTTON, "btn", "Action"; w = 140.0f0, h = 32.0f0)
    ui_button!(ui, widget_id("dp_sld"), "+ Slider"; height = 28.0f0) && _studio_design_add!(app, DW_SLIDER, "slider", "Gain"; w = 200.0f0, h = 28.0f0)
    ui_button!(ui, widget_id("dp_chk"), "+ Checkbox"; height = 28.0f0) && _studio_design_add!(app, DW_CHECKBOX, "chk", "Enabled"; w = 160.0f0, h = 24.0f0)
    ui_button!(ui, widget_id("dp_gau"), "+ Gauge"; height = 28.0f0) && _studio_design_add!(app, DW_GAUGE, "gauge", "Pressure"; w = 160.0f0, h = 128.0f0)
    ui_button!(ui, widget_id("dp_led"), "+ LED"; height = 28.0f0) && _studio_design_add!(app, DW_LED, "led", "Interlock"; w = 150.0f0, h = 26.0f0)
    ui_button!(ui, widget_id("dp_fc"), "+ FreeCanvas"; height = 28.0f0) && _studio_design_add!(app, DW_FREE_CANVAS, "canvas", "Free Canvas"; w = 320.0f0, h = 180.0f0)
    ui_spacer!(ui; weight = 1.0f0)
    if sc.selected_id > Int32(1)
        if ui_button!(ui, widget_id("dp_del"), "Delete Selected"; height = 28.0f0)
            design_delete_node!(sc, sc.selected_id)
        end
    end
    end_container!(ui)

    split_second!(ui)
    begin_split!(ui, widget_id("st_ds_split_r"); vertical = false, default_ratio = 0.62f0, min_px = 220.0f0, weight = 1.0f0)
    ui_design_canvas!(ui, list, widget_id("st_design_cvs"), sc; width = 0.0f0, height = 0.0f0, weight = 1.0f0)

    split_second!(ui)
    begin_panel!(ui, "Live Julia Codegen"; weight = 1.0f0, padding = Edges(6.0f0), gap = 4.0f0)
    ui_code_editor!(ui, widget_id("st_design_code"), app.design_code_buf; syntax = SYNTAX_JULIA,
                    show_line_numbers = true, read_only = true, weight = 1.0f0)
    end_container!(ui)
    end_split!(ui)
    end_split!(ui)
    return nothing
end

function _studio_workspace_attach!(app::StudioInspectorAppState, ui::UIContext)::Nothing
    th = ui.theme
    cli = app.dev_client

    begin_hstack!(ui; gap = 6.0f0, height = 34.0f0, align = ALIGN_CENTER)
    ui_label!(ui, "Host:"; size_px = 12.0f0, color = th.text_muted)
    ui_text_input!(ui, widget_id("at_host"), app.attach_host_tb; width = 140.0f0, height = 28.0f0)
    ui_label!(ui, "Port:"; size_px = 12.0f0, color = th.text_muted)
    ui_text_input!(ui, widget_id("at_port"), app.attach_port_tb; width = 76.0f0, height = 28.0f0)
    ui_label!(ui, "Token:"; size_px = 12.0f0, color = th.text_muted)
    ui_text_input!(ui, widget_id("at_tok"), app.attach_tok_tb; width = 140.0f0, height = 28.0f0)
    if cli.connected || cli.connecting
        if ui_button!(ui, widget_id("at_disc"), "Disconnect"; min_w = 96.0f0, height = 28.0f0)
            dev_client_disconnect!(cli)
            app.status_msg = "Disconnected from target"
        end
    else
        if ui_button!(ui, widget_id("at_conn"), "Connect"; min_w = 88.0f0, height = 28.0f0)
            host = text_buffer_string(app.attach_host_tb)
            port = UInt16(clamp(_studio_tb_parse_u64(app.attach_port_tb, UInt64(9449)), UInt64(1), UInt64(65535)))
            tok = _studio_tb_parse_u64(app.attach_tok_tb, UInt64(0))
            ok = dev_client_connect!(cli, isempty(host) ? "127.0.0.1" : host, port; token = tok)
            app.status_msg = ok ? "Connecting to DevServer..." : "Connect failed"
        end
    end
    st_lbl = cli.authenticated ? "Authenticated" : (cli.connecting ? "Connecting..." : "Disconnected")
    st_kind = cli.authenticated ? STATUS_OK : (cli.connecting ? STATUS_WARN : STATUS_OFF)
    ui_led!(ui, st_lbl, st_kind)
    ui_spacer!(ui; weight = 1.0f0)
    end_container!(ui)

    begin_split!(ui, widget_id("st_at_split"); vertical = false, default_ratio = 0.56f0, min_px = 240.0f0, weight = 1.0f0)
    begin_panel!(ui, "Remote Live Tree"; weight = 1.0f0, padding = Edges(8.0f0), gap = 6.0f0)
    begin_hstack!(ui; gap = 5.0f0, height = 28.0f0)
    if ui_button!(ui, widget_id("at_tree"), "Tree"; min_w = 60.0f0, height = 26.0f0) && cli.authenticated
        dev_client_req_tree!(cli)
        dev_client_req_knobs!(cli)
    end
    if ui_button!(ui, widget_id("at_grid"), "Grid"; min_w = 58.0f0, height = 26.0f0) && cli.authenticated
        app.attach_grid_on = !app.attach_grid_on
        dev_client_set_overlay!(cli; grid = app.attach_grid_on, rulers = app.attach_rulers_on)
    end
    if ui_button!(ui, widget_id("at_rul"), "Rulers"; min_w = 68.0f0, height = 26.0f0) && cli.authenticated
        app.attach_rulers_on = !app.attach_rulers_on
        dev_client_set_overlay!(cli; grid = app.attach_grid_on, rulers = app.attach_rulers_on)
    end
    if ui_button!(ui, widget_id("at_cap"), "Capture"; min_w = 74.0f0, height = 26.0f0) && cli.authenticated
        dev_client_req_capture!(cli)
    end
    if ui_button!(ui, widget_id("at_push"), "Push Design"; min_w = 94.0f0, height = 26.0f0) && cli.authenticated
        dev_client_sync_scene!(cli, app.design_scene)
        app.status_msg = "Pushed DesignScene to target"
        push_toast!(app.toasts, app.status_msg; severity = TOAST_SUCCESS)
    end
    ui_spacer!(ui; weight = 1.0f0)
    end_container!(ui)

    nshow = min(Int(cli.tree_count), 18)
    if nshow == 0
        ui_label!(ui, "Start any app with --dev-port=9449 --dev-no-auth, then Connect & Refresh Tree.";
                  size_px = 13.0f0, color = th.text_muted)
    else
        @inbounds for i in 1:nshow
            nd = cli.tree[i]
            sel = nd.key == cli.selected_key
            begin_hstack!(ui; gap = 8.0f0, height = 24.0f0, align = ALIGN_CENTER)
            if ui_button!(ui, widget_id(Int32(200_000 + i)), _studio_node_kind_label(nd.kind); min_w = 96.0f0, height = 22.0f0)
                cli.selected_key = nd.key
            end
            ui_metric!(ui, "#", Float32(nd.node_idx); is_int = true, size_px = 12.0f0, label_color = th.text_muted, value_color = sel ? th.accent_hover : th.text)
            ui_metric!(ui, "X:", nd.rect.x; is_int = true, size_px = 12.0f0, label_color = th.text_muted, value_color = th.text)
            ui_metric!(ui, "Y:", nd.rect.y; is_int = true, size_px = 12.0f0, label_color = th.text_muted, value_color = th.text)
            ui_metric!(ui, "W:", nd.rect.w; is_int = true, size_px = 12.0f0, label_color = th.text_muted, value_color = th.text)
            ui_metric!(ui, "H:", nd.rect.h; is_int = true, size_px = 12.0f0, label_color = th.text_muted, value_color = th.text)
            ui_spacer!(ui; weight = 1.0f0)
            end_container!(ui)
        end
    end
    ui_spacer!(ui; weight = 1.0f0)
    end_container!(ui)

    split_second!(ui)
    begin_panel!(ui, "Remote Knobs & Session"; weight = 1.0f0, padding = Edges(8.0f0), gap = 6.0f0)
    begin_hstack!(ui; gap = 10.0f0, height = 26.0f0, align = ALIGN_CENTER)
    ui_metric!(ui, "Nodes:", Float32(cli.tree_count); is_int = true, size_px = 12.0f0, label_color = th.text_muted, value_color = th.accent_hover)
    ui_metric!(ui, "Knobs:", Float32(cli.knob_count); is_int = true, size_px = 12.0f0, label_color = th.text_muted, value_color = th.accent_hover)
    ui_metric!(ui, "ACKs:", Float32(cli.ack_count); is_int = true, size_px = 12.0f0, label_color = th.text_muted, value_color = th.success)
    if ui_button!(ui, widget_id("at_ping"), "Ping"; min_w = 64.0f0, height = 24.0f0) && cli.authenticated
        dev_client_ping!(cli)
    end
    ui_spacer!(ui; weight = 1.0f0)
    end_container!(ui)

    nk = min(Int(cli.knob_count), 12)
    if nk == 0
        ui_label!(ui, "No remote dev_knob! hooks loaded yet."; size_px = 13.0f0, color = th.text_muted)
    else
        @inbounds for i in 1:nk
            kb = cli.knobs[i]
            kid = widget_id(Int32(210_000 + i))
            if kb.kind == Strata.KNOB_BOOL
                nb = ui_checkbox!(ui, kid, kb.name, kb.val_bool; height = 24.0f0)
                if nb != kb.val_bool
                    cli.knobs[i] = RemoteKnobInfo(kb.hash, kb.kind, nb, kb.val_f64, kb.min_f64, kb.max_f64, kb.val_i32, kb.min_i32, kb.max_i32, kb.name)
                    cli.authenticated && dev_client_set_knob!(cli, kb.hash, nb)
                end
            elseif kb.kind == Strata.KNOB_CMD
                if ui_button!(ui, kid, kb.name; height = 26.0f0) && cli.authenticated
                    dev_client_trigger_cmd!(cli, kb.hash)
                end
            elseif kb.kind == Strata.KNOB_I32
                lo = Float32(kb.min_i32)
                hi = Float32(kb.max_i32 > kb.min_i32 ? kb.max_i32 : kb.min_i32 + Int32(1))
                nv = ui_slider!(ui, kid, kb.name, Float32(kb.val_i32), lo, hi; height = 26.0f0)
                ni = clamp(unsafe_trunc(Int32, round(nv)), kb.min_i32, kb.max_i32 > kb.min_i32 ? kb.max_i32 : kb.min_i32 + Int32(1))
                if ni != kb.val_i32
                    cli.knobs[i] = RemoteKnobInfo(kb.hash, kb.kind, kb.val_bool, Float64(ni), kb.min_f64, kb.max_f64, ni, kb.min_i32, kb.max_i32, kb.name)
                    cli.authenticated && dev_client_set_knob!(cli, kb.hash, ni)
                end
            else
                lo = Float32(kb.min_f64)
                hi = Float32(kb.max_f64 > kb.min_f64 ? kb.max_f64 : kb.min_f64 + 1.0)
                nv = ui_slider!(ui, kid, kb.name, Float32(kb.val_f64), lo, hi; height = 26.0f0)
                if nv != Float32(kb.val_f64)
                    cli.knobs[i] = RemoteKnobInfo(kb.hash, kb.kind, kb.val_bool, Float64(nv), kb.min_f64, kb.max_f64, kb.val_i32, kb.min_i32, kb.max_i32, kb.name)
                    cli.authenticated && dev_client_set_knob!(cli, kb.hash, Float64(nv))
                end
            end
        end
    end
    ui_spacer!(ui; weight = 1.0f0)
    end_container!(ui)
    end_split!(ui)
    return nothing
end

function build_studio_frame!(list::DrawList, app::StudioInspectorAppState, ui::UIContext,
                             w::Float32, h::Float32, metrics::AppMetrics)::Nothing
    reset!(list)
    step_toasts!(app.toasts, ui.dt > 0.0f0 ? ui.dt : 0.016f0)
    base_th = _studio_with_radius(_studio_preset_theme(app.combo_sel, app.light_mode), app.radius_px)
    set_theme!(ui, base_th)
    th = ui.theme

    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    begin_vstack!(ui; gap = 0.0f0, padding = Edges(0.0f0), weight = 1.0f0)

    _studio_menu_and_shortcuts!(app, ui, metrics)

    begin_vstack!(ui; gap = 6.0f0, padding = Edges(6.0f0), weight = 1.0f0)
    if app.workspace_mode == Int32(2)
        _studio_workspace_designer!(list, app, ui)
    elseif app.workspace_mode == Int32(3)
        _studio_workspace_attach!(app, ui)
    else
        begin_dock_space!(ui, widget_id("studio_dock"), app.dock; weight = 1.0f0)
        if begin_dock_pane!(ui, app.dock, PANE_EXPLORER; padding = Edges(8.0f0), gap = 4.0f0)
            _studio_pane_explorer!(app, ui)
            end_dock_pane!(ui)
        end
        if begin_dock_pane!(ui, app.dock, PANE_EDITOR; padding = Edges(6.0f0), gap = 4.0f0)
            _studio_pane_editor!(app, ui)
            end_dock_pane!(ui)
        end
        if begin_dock_pane!(ui, app.dock, PANE_PREVIEW; padding = Edges(10.0f0), gap = 8.0f0)
            _studio_pane_preview!(app, ui)
            end_dock_pane!(ui)
        end
        if begin_dock_pane!(ui, app.dock, PANE_INSPECTOR; padding = Edges(8.0f0), gap = 6.0f0)
            _studio_pane_inspector!(app, ui)
            end_dock_pane!(ui)
        end
        end_dock_space!(ui)
    end
    end_container!(ui)

    # Status Bar
    begin_status_bar!(ui)
    file_lbl = app.active_file == Int32(1) ? "src/theme.jl" : (app.active_file == Int32(2) ? "config/studio.ini" : "Grid Preview")
    ui_status_item!(ui, file_lbl; color = th.accent_hover)
    ui_status_item!(ui, app.status_msg; color = th.text_muted, weight = 1.0f0)
    end_status_bar!(ui)

    end_container!(ui)
    cmd = ui_command_palette!(ui, widget_id("st_pal"), app.pal_st, app.pal_items)
    cmd > Int32(0) && _studio_exec_cmd!(app, cmd)

    fd_acc, fd_scan = ui_file_dialog!(ui, widget_id("st_fd"), app.file_dlg)
    fd_scan && file_dialog_scan_dir!(app.file_dlg)
    if fd_acc && !isempty(app.file_dlg.result_path)
        txt = _studio_read_file_text(app.file_dlg.result_path)
        if !isempty(txt)
            code_buffer_set!(app.code_jl, txt)
            app.active_file = Int32(1)
            app.status_msg = "Loaded file"
            push_toast!(app.toasts, "Loaded file into editor"; severity = TOAST_SUCCESS)
        end
    end

    ui_toasts!(ui, app.toasts)
    end_frame!(ui, list)
    return nothing
end

build_studio_frame!(list::DrawList, app::StudioInspectorAppState, ui::UIContext, w::Float32, h::Float32)::Nothing =
    build_studio_frame!(list, app, ui, w, h, app.default_metrics)

function build_studio_detached_pane_frame!(list::DrawList, app::StudioInspectorAppState,
                                           pane_id::WidgetID, ui::UIContext,
                                           w::Float32, h::Float32, metrics::AppMetrics)::Nothing
    reset!(list)
    base_th = _studio_with_radius(_studio_preset_theme(app.combo_sel, app.light_mode), app.radius_px)
    set_theme!(ui, base_th)
    th = ui.theme
    pi = dock_find_pane(app.dock, pane_id)
    title = pi > Int32(0) ? (@inbounds app.dock.pane_titles[pi]) : "Detached Pane"

    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    begin_vstack!(ui; gap = 6.0f0, padding = Edges(8.0f0), weight = 1.0f0)
    begin_hstack!(ui; gap = 8.0f0, height = 30.0f0)
    ui_label!(ui, title; size_px = 14.0f0, color = th.text, bold = true, weight = 1.0f0)
    if ui_button!(ui, widget_id("det_redock"), "Re-Dock"; min_w = 88.0f0, height = 28.0f0)
        app.redock_req_id = pane_id
    end
    end_container!(ui)

    begin_panel!(ui, title; weight = 1.0f0, padding = Edges(8.0f0), gap = 6.0f0)
    if pane_id == PANE_EXPLORER
        _studio_pane_explorer!(app, ui)
    elseif pane_id == PANE_EDITOR
        _studio_pane_editor!(app, ui)
    elseif pane_id == PANE_PREVIEW
        _studio_pane_preview!(app, ui)
    else
        _studio_pane_inspector!(app, ui)
    end
    end_container!(ui)
    end_container!(ui)
    end_frame!(ui, list)
    return nothing
end

build_studio_detached_pane_frame!(list::DrawList, app::StudioInspectorAppState, pane_id::WidgetID,
                                  ui::UIContext, w::Float32, h::Float32)::Nothing =
    build_studio_detached_pane_frame!(list, app, pane_id, ui, w, h, app.default_metrics)
