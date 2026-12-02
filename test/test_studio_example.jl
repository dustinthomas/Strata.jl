using Test
using Strata

include(joinpath(@__DIR__, "..", "examples", "studio_inspector", "studio_app.jl"))

@testset "Strata Studio / Inspector Example Tests" begin
    atlas = empty_sdf_atlas()
    input = InputState()
    ui = UIContext(atlas, input)
    list = DrawList(16384)
    app = StudioInspectorAppState()

    # Steady-state 0 B/frame in dark & light themes
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    @test (@allocated build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)) == 0
    app.light_mode = true
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    @test (@allocated build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)) == 0
    app.light_mode = false

    # Tree leaf click switches active file to config/studio.ini
    r_ini = widget_rect(ui, widget_id("tr_ini"))
    input.mouse_x = r_ini.x + 12.0f0; input.mouse_y = r_ini.y + 10.0f0; input.mouse_clicked = true
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    input.mouse_clicked = false
    @test app.active_file == Int32(2)
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    @test (@allocated build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)) == 0

    # ColorPicker drag updates live accent_color
    cpr = widget_rect(ui, widget_id("in_cp"))
    sv_r, _, _ = Strata._cp_rects(cpr)
    old_col = app.accent_color
    input.mouse_x = sv_r.x + sv_r.w * 0.25f0; input.mouse_y = sv_r.y + sv_r.h * 0.25f0
    input.mouse_clicked = true; input.mouse_down = true
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    input.mouse_clicked = false; input.mouse_down = false
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    @test app.accent_color != old_col

    # Ctrl+K opens Command Palette & executes Toggle Theme
    clear_focus!(ui)
    input.last_key = KEY_K; input.key_mod = MOD_CTRL
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    input.last_key = Int32(0); input.key_mod = MOD_NONE
    @test app.pal_st.is_open
    input_push_text!(input, "theme")
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    input.text_len = Int32(0)
    input.last_key = KEY_RETURN
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    input.last_key = Int32(0)
    @test !app.pal_st.is_open
    @test app.light_mode == true

    # Regression: clicking "Palette (Ctrl+K)" button opens & keeps palette open (even on 2nd open)
    pbtn_r = widget_rect(ui, widget_id("st_pal_btn"))
    input.mouse_x = pbtn_r.x + 12.0f0; input.mouse_y = pbtn_r.y + 10.0f0; input.mouse_clicked = true
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    input.mouse_clicked = false
    @test app.pal_st.is_open
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    @test app.pal_st.is_open
    input.last_key = KEY_ESCAPE
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    input.last_key = Int32(0)
    @test !app.pal_st.is_open
    input.mouse_x = pbtn_r.x + 12.0f0; input.mouse_y = pbtn_r.y + 10.0f0; input.mouse_clicked = true
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    input.mouse_clicked = false
    @test app.pal_st.is_open
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    @test app.pal_st.is_open
    input.last_key = KEY_ESCAPE
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    input.last_key = Int32(0)
    @test !app.pal_st.is_open

    # Preset themes: Cobalt Dark (1), Slate Light (2), Emerald Lab (3), Amber Controls (4)
    _studio_apply_preset!(app, Int32(1))
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    th_cobalt = ui.theme
    acc_cobalt = app.accent_color

    _studio_apply_preset!(app, Int32(2))
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    @test app.light_mode == true
    @test ui.theme == light_theme()

    _studio_apply_preset!(app, Int32(3))
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    @test !app.light_mode
    th_emerald = ui.theme
    acc_emerald = app.accent_color
    @test (@allocated build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)) == 0

    _studio_apply_preset!(app, Int32(4))
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    @test !app.light_mode
    th_amber = ui.theme
    acc_amber = app.accent_color
    @test (@allocated build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)) == 0

    @test th_emerald.bg != th_cobalt.bg
    @test th_amber.bg != th_cobalt.bg
    @test th_emerald.bg != th_amber.bg
    @test th_emerald.surface != th_amber.surface
    @test th_emerald.accent != th_amber.accent
    @test th_emerald.border != th_amber.border
    @test acc_emerald != acc_amber
    @test acc_emerald != acc_cobalt
    @test acc_amber != acc_cobalt

    # Radius slider: quick-click jump + live 0px..16px propagation across UI at 0 B/frame
    r_rad = widget_rect(ui, widget_id("in_rad"))
    input.mouse_x = r_rad.x + r_rad.w * 0.25f0
    input.mouse_y = r_rad.y + r_rad.h * 0.5f0
    input.mouse_clicked = true
    input.mouse_down = false
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    input.mouse_clicked = false
    @test isapprox(app.radius_px, 4.0f0; atol = 0.25f0)

    input.mouse_x = r_rad.x
    input.mouse_clicked = true
    input.mouse_down = true
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    input.mouse_clicked = false
    input.mouse_down = false
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    @test app.radius_px == 0.0f0
    @test ui.theme.radius_sm == 0.0f0
    @test ui.theme.radius_md == 0.0f0
    @test (@allocated build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)) == 0

    input.mouse_x = r_rad.x + r_rad.w
    input.mouse_clicked = true
    input.mouse_down = true
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    input.mouse_clicked = false
    input.mouse_down = false
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    @test app.radius_px == 16.0f0
    @test ui.theme.radius_sm == 16.0f0
    @test ui.theme.radius_md == 24.0f0
    b1_idx = findfirst(i -> ui.layout.nodes[i].id == widget_id("pv_b1"), 1:Int(ui.layout.count))
    prog_idx = findfirst(i -> ui.layout.nodes[i].kind == Strata.NODE_PROGRESS, 1:Int(ui.layout.count))
    @test b1_idx !== nothing && ui.layout.nodes[b1_idx].radius == 16.0f0
    @test prog_idx !== nothing && ui.layout.nodes[prog_idx].radius == 16.0f0
    @test (@allocated build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)) == 0

    # Milestone 8: Pop-Out Detached Pane (0 B/frame) & Re-Dock + INI Layout Persistence + File Dialog
    pi_ins = dock_find_pane(app.dock, PANE_INSPECTOR)
    @test pi_ins > Int32(0)
    dock_set_floating!(app.dock, pi_ins, true)
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    @test !dock_pane_visible(app.dock, PANE_INSPECTOR)

    ui_det = UIContext(atlas, InputState())
    list_det = DrawList(8192)
    build_studio_detached_pane_frame!(list_det, app, PANE_INSPECTOR, ui_det, 460.0f0, 560.0f0)
    build_studio_detached_pane_frame!(list_det, app, PANE_INSPECTOR, ui_det, 460.0f0, 560.0f0)
    @test (@allocated build_studio_detached_pane_frame!(list_det, app, PANE_INSPECTOR, ui_det, 460.0f0, 560.0f0)) == 0

    r_rd = widget_rect(ui_det, widget_id("det_redock"))
    ui_det.input.mouse_x = r_rd.x + 12.0f0; ui_det.input.mouse_y = r_rd.y + 10.0f0; ui_det.input.mouse_clicked = true
    build_studio_detached_pane_frame!(list_det, app, PANE_INSPECTOR, ui_det, 460.0f0, 560.0f0)
    @test app.redock_req_id == PANE_INSPECTOR
    dock_set_floating!(app.dock, pi_ins, false)
    app.redock_req_id = WIDGET_ID_NONE
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    @test dock_pane_visible(app.dock, PANE_INSPECTOR)

    # Save & Load Dock Layout via SettingsStore
    mktempdir() do td
        app.layout_path = joinpath(td, "studio_layout.ini")
        _studio_exec_cmd!(app, Int32(8))
        @test isfile(app.layout_path)
        _studio_reset_dock!(app.dock)
        _studio_exec_cmd!(app, Int32(9))
        build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
        @test dock_pane_visible(app.dock, PANE_INSPECTOR)

        # File Dialog load into CodeBuffer
        f_sample = joinpath(td, "loaded.jl")
        write(f_sample, "x = 42\n")
        open_file_dialog!(app.file_dlg; start_dir = td)
        file_dialog_scan_dir!(app.file_dlg)
        Strata._fd_set_text!(app.file_dlg.filename_buf, "loaded.jl")
        build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
        r_ok = widget_rect(ui, widget_id("fd_ok"))
        input.mouse_x = r_ok.x + 10.0f0; input.mouse_y = r_ok.y + 10.0f0; input.mouse_clicked = true
        build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
        input.mouse_clicked = false
        @test code_buffer_string(app.code_jl) == "x = 42\n"
    end

    # Milestone 10: Studio Visual Designer & Live Attach workspaces (0 B/frame)
    app.workspace_mode = Int32(2)
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    @test (@allocated build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)) == 0
    @test widget_rect(ui, widget_id("st_ds_split_l")).w > 100.0f0
    @test widget_rect(ui, widget_id("st_ds_split_r")).w > 200.0f0
    app.design_scene.play_mode = true
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    @test (@allocated build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)) == 0
    app.design_scene.play_mode = false

    n_before = length(app.design_scene.nodes)
    rev_before = app.design_code_rev
    _studio_design_add!(app, DW_BUTTON, "extra_btn", "Extra")
    @test length(app.design_scene.nodes) == n_before + 1
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    @test app.design_code_rev != rev_before
    gen_code = code_buffer_string(app.design_code_buf)
    @test occursin("Extra", gen_code)
    @test Meta.parse("begin\n$gen_code\nend") isa Expr
    @test design_undo!(app.design_scene)
    @test length(app.design_scene.nodes) == n_before

    # Live Attach workspace + in-process DevServer round-trip at 0 B/frame
    app.workspace_mode = Int32(3)
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
    @test (@allocated build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)) == 0

    srv = DevServer(; no_auth = true)
    @test dev_server_start!(srv; port = UInt16(0))
    try
        @test dev_client_connect!(app.dev_client, "127.0.0.1", srv.port)
        for _ in 1:25
            dev_server_poll!(srv, ui)
            dev_client_poll!(app.dev_client)
            app.dev_client.authenticated && break
            Strata.platform_sleep_us(UInt32(2000))
        end
        @test app.dev_client.authenticated
        dev_client_req_tree!(app.dev_client)
        dev_client_req_knobs!(app.dev_client)
        for _ in 1:25
            dev_server_poll!(srv, ui)
            dev_client_poll!(app.dev_client)
            app.dev_client.tree_count > Int32(0) && break
            Strata.platform_sleep_us(UInt32(2000))
        end
        @test app.dev_client.tree_count > Int32(0)
        # Hash-based dev_client_set_knob! & dev_client_trigger_cmd! methods + KNOB_I32/KNOB_CMD
        @test dev_client_set_knob!(app.dev_client, widget_id("Speed").raw, 3.5)
        @test dev_client_set_knob!(app.dev_client, widget_id("Flag").raw, true)
        @test dev_client_set_knob!(app.dev_client, widget_id("Count").raw, Int32(7))
        @test dev_client_trigger_cmd!(app.dev_client, widget_id("Fire").raw)
        app.dev_client.knobs = Strata.RemoteKnobInfo[
            Strata.RemoteKnobInfo(UInt64(1), Strata.KNOB_F32, false, 1.5, 0.1, 5.0, Int32(0), Int32(0), Int32(0), "Sim Speed"),
            Strata.RemoteKnobInfo(UInt64(2), Strata.KNOB_I32, false, 7.0, 0.0, 10.0, Int32(7), Int32(0), Int32(10), "Count"),
            Strata.RemoteKnobInfo(UInt64(3), Strata.KNOB_CMD, false, 0.0, 0.0, 0.0, Int32(0), Int32(0), Int32(0), "Trigger")
        ]
        app.dev_client.knob_count = Int32(3)
        build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
        build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
        @test (@allocated build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)) == 0

        # Dragging Attach split bar resizes panels smoothly at 0 B/frame
        sr_at = widget_rect(ui, widget_id("st_at_split"))
        @test sr_at.w > 400.0f0
        slot_at = Strata.state_get_or_insert!(ui.store, widget_id("st_at_split"), ui.frame_index)
        r_before = ui.store.entries[slot_at].split_ratio
        div_x = sr_at.x + sr_at.w * r_before
        input.mouse_x = div_x; input.mouse_y = sr_at.y + sr_at.h * 0.5f0
        input.mouse_clicked = true; input.mouse_down = true
        build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
        input.mouse_clicked = false; input.mouse_x = div_x + 80.0f0
        build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
        input.mouse_down = false
        build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)
        @test ui.store.entries[slot_at].split_ratio > r_before
        @test (@allocated build_studio_frame!(list, app, ui, 1380.0f0, 860.0f0)) == 0
    finally
        dev_client_disconnect!(app.dev_client)
        dev_server_stop!(srv)
    end
end
