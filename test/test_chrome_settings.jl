using Test
using Strata

mutable struct ChromeTestState
    action_count::Int
    saved_clicked::Bool
    sec_open::Bool
    btn_clicked::Bool
    toasts::ToastQueue
end

function _render_chrome_test!(list::DrawList, ui::UIContext, st::ChromeTestState)::Nothing
    reset!(list)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, 960.0f0, 640.0f0), 0.016f0)
    begin_vstack!(ui; gap = 6.0f0, padding = Edges(0.0f0), weight = 1.0f0)

    begin_menu_bar!(ui; height = 28.0f0)
    if begin_menu!(ui, widget_id("m_file"), "File"; width = 180.0f0)
        if ui_menu_item!(ui, widget_id("mi_save"), "Save Settings"; shortcut = "Ctrl+S")
            st.saved_clicked = true
            st.action_count += 1
        end
        if ui_menu_item!(ui, widget_id("mi_quit"), "Quit")
            st.action_count += 1
        end
        end_menu!(ui)
    end
    if begin_menu!(ui, widget_id("m_view"), "View"; width = 160.0f0)
        if ui_menu_item!(ui, widget_id("mi_theme"), "Toggle Theme"; shortcut = "Ctrl+T")
            st.action_count += 1
        end
        end_menu!(ui)
    end
    end_menu_bar!(ui)

    begin_vstack!(ui; gap = 6.0f0, padding = Edges(10.0f0), weight = 1.0f0)
    st.sec_open = begin_section!(ui, widget_id("sec_ctrl"), "Controls"; default_open = true)
    if st.sec_open
        if ui_button!(ui, widget_id("sec_btn"), "Run Action")
            st.btn_clicked = true
        end
        end_section!(ui)
    end
    ui_spacer!(ui; weight = 1.0f0)
    end_container!(ui)

    begin_status_bar!(ui; height = 24.0f0)
    ui_status_item!(ui, "MODE: AUTO"; color = ui.theme.accent_hover)
    ui_spacer!(ui; weight = 1.0f0)
    ui_status_item!(ui, "60.0 FPS"; mono = true)
    end_status_bar!(ui)

    end_container!(ui)
    ui_toasts!(ui, st.toasts)
    end_frame!(ui, list)
    return nothing
end

@testset "Workstation Chrome & Trim-Safe INI SettingsStore" begin
    atlas = empty_sdf_atlas()
    input = InputState()
    ui = UIContext(atlas, input)
    list = DrawList(8192)

    @testset "Menu Bar, Accordion, Status Bar, Toasts & Shortcuts (0 B/frame)" begin
        tq = ToastQueue(4)
        push_toast!(tq, "Settings saved"; severity = TOAST_SUCCESS, duration_s = 2.0f0)
        push_toast!(tq, "Interlock active"; severity = TOAST_WARN, duration_s = 1.0f0)
        st = ChromeTestState(0, false, true, false, tq)

        _render_chrome_test!(list, ui, st)
        _render_chrome_test!(list, ui, st)
        @test (@allocated _render_chrome_test!(list, ui, st)) == 0
        @test st.sec_open

        # Toasts must NOT block pointer hit-testing for underlying widgets
        @test !overlay_pointer_captured(ui.overlays)

        # Open File menu & verify Z_POPUP dropdown item click
        fr = widget_rect(ui, widget_id("m_file"))
        input.mouse_x = fr.x + 10.0f0; input.mouse_y = fr.y + 10.0f0; input.mouse_clicked = true
        _render_chrome_test!(list, ui, st)
        input.mouse_clicked = false
        _render_chrome_test!(list, ui, st)
        @test ui.overlays.menu_bar_open_id != WIDGET_ID_NONE

        # Hover View menu switches open menu seamlessly
        vr = widget_rect(ui, widget_id("m_view"))
        input.mouse_x = vr.x + 10.0f0; input.mouse_y = vr.y + 10.0f0
        _render_chrome_test!(list, ui, st)
        @test ui.overlays.menu_bar_open_id == Strata._scoped_id(ui, widget_id("m_view"))

        # Switch back to File and click Save Settings item
        input.mouse_x = fr.x + 10.0f0; input.mouse_y = fr.y + 10.0f0
        _render_chrome_test!(list, ui, st)
        drop_r = widget_rect(ui, Strata._scoped_id(ui, widget_id(Int32(77), Strata._scoped_id(ui, widget_id("m_file")))))
        @test drop_r.w > 100.0f0
        input.mouse_x = drop_r.x + 20.0f0; input.mouse_y = drop_r.y + 12.0f0; input.mouse_clicked = true
        _render_chrome_test!(list, ui, st)
        input.mouse_clicked = false
        @test st.saved_clicked
        @test st.action_count == 1
        @test ui.overlays.menu_bar_open_id == WIDGET_ID_NONE

        # Accordion toggle collapses & hides child button
        sr = widget_rect(ui, widget_id("sec_ctrl"))
        input.mouse_x = sr.x + 15.0f0; input.mouse_y = sr.y + 12.0f0; input.mouse_clicked = true
        _render_chrome_test!(list, ui, st)
        input.mouse_clicked = false
        @test !st.sec_open
        _render_chrome_test!(list, ui, st)
        @test !st.sec_open

        # Toast expiry
        step_toasts!(tq, 1.2f0)
        @test tq.count == Int32(1)
        @test (@allocated step_toasts!(tq, 0.1f0)) == 0
        step_toasts!(tq, 1.0f0)
        @test tq.count == Int32(0)

        # Shortcut helper (Ctrl+S, plain key blocked when focused)
        clear_focus!(ui)
        input.last_key = KEY_S; input.key_mod = MOD_CTRL
        @test shortcut_pressed(ui, KEY_S, MOD_CTRL)
        @test !shortcut_pressed(ui, KEY_S, MOD_NONE)
        input.last_key = KEY_R; input.key_mod = MOD_NONE
        @test shortcut_pressed(ui, KEY_R, MOD_NONE)
        request_focus!(ui, widget_id("sec_btn"))
        _render_chrome_test!(list, ui, st)
        input.last_key = KEY_R; input.key_mod = MOD_NONE
        @test !shortcut_pressed(ui, KEY_R, MOD_NONE)
        input.last_key = Int32(0); input.key_mod = MOD_NONE
    end

    @testset "Trim-Safe INI SettingsStore Round-Trip & Corrupt/Missing Fallback" begin
        mktempdir() do dir
            path = joinpath(dir, "hmi_test.ini")
            st = SettingsStore()
            @test !settings_load!(st, path) # missing file -> false, no throw
            @test settings_get_float(st, "process", "temp_sp", 250.0) == 250.0

            settings_set!(st, "ui", "light_mode", true)
            settings_set!(st, "process", "mode", Int64(2))
            settings_set!(st, "process", "temp_sp", 315.5)
            settings_set!(st, "process", "recipe", "Bakeout_A")
            @test settings_save(st, path)

            st2 = SettingsStore()
            @test settings_load!(st2, path)
            @test settings_get_bool(st2, "ui", "light_mode", false) == true
            @test settings_get_int(st2, "process", "mode", Int64(1)) == Int64(2)
            @test settings_get_float(st2, "process", "temp_sp", 0.0) == 315.5
            @test settings_get_string(st2, "process", "recipe", "") == "Bakeout_A"

            # Corrupt INI file falls back cleanly to typed defaults
            bad_path = joinpath(dir, "bad.ini")
            write(bad_path, "# comment\nnot_a_kv_line\n[process]\ntemp_sp = not_a_number\nmode = abc\nlight_mode = maybe\n")
            st3 = SettingsStore()
            @test settings_load!(st3, bad_path)
            @test settings_get_float(st3, "process", "temp_sp", 222.0) == 222.0
            @test settings_get_int(st3, "process", "mode", Int64(3)) == Int64(3)
            @test settings_get_bool(st3, "process", "light_mode", true) == true
        end
    end

    @testset "P2-A: INI [theme.tokens] Round-Trip & Backward Compatibility" begin
        mktempdir() do dir
            th = starship_theme()
            tk = with_tokens(theme_tokens(th);
                space_xs = 3.0f0, space_sm = 5.0f0, space_md = 10.0f0, space_lg = 18.0f0,
                radius_lg = 20.0f0, shadow_color = ColorRGBA(0x33112233),
                shadow_blur_sm = 3.0f0, shadow_blur_md = 9.0f0, shadow_blur_lg = 18.0f0,
                glow_color = rgba(56, 189, 248, 120), glow_blur = 12.0f0,
                focus_ring_width = 3.5f0, anim_speed = 14.0f0,
                button_text_align = TEXT_START, form_label_align = TEXT_END
            )
            p_full = joinpath(dir, "full_tokens.ini")
            @test save_theme_ini(p_full, th, tk)
            th2, tk2 = load_theme_ini_tokens(p_full)
            @test th2 == th
            @test tk2 == tk
            @test load_theme_ini(p_full) == th

            # Backward compatibility: INI without [theme.tokens] falls back to theme_tokens(loaded_th)
            p_legacy = joinpath(dir, "legacy.ini")
            @test save_theme_ini(p_legacy, light_theme())
            th_l, tk_l = load_theme_ini_tokens(p_legacy)
            @test th_l == light_theme()
            @test tk_l == theme_tokens(light_theme())

            # Unknown & garbled keys in [theme.tokens] are safely ignored
            p_garbled = joinpath(dir, "garbled.ini")
            write(p_garbled, read(p_legacy, String) * "\n[theme.tokens]\nunknown_key = 999\nspace_md = not_a_float\nshadow_color = #ZZZZZZ\nanim_speed = -5.0\nbutton_text_align = bogus,align\nspace_lg = 22.0\n")
            th_g, tk_g = load_theme_ini_tokens(p_garbled)
            @test th_g == light_theme()
            @test tk_g.space_md == theme_tokens(light_theme()).space_md
            @test tk_g.shadow_color == theme_tokens(light_theme()).shadow_color
            @test tk_g.anim_speed == theme_tokens(light_theme()).anim_speed
            @test tk_g.button_text_align == theme_tokens(light_theme()).button_text_align
            @test tk_g.space_lg == 22.0f0
        end
    end
end
