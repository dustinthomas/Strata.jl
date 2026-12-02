using Test
using Strata

function run_e2e_ui_replay(cpu_only::Bool = false)
    mkpath("build")
    fpath = default_system_font_path()
    atlas = ncodeunits(fpath) > 0 ? load_sdf_font(fpath; base_px = 40, atlas_size = 1536) : empty_sdf_atlas()

    W, H = 960, 640
    fb = Framebuffer(W, H)
    gl = cpu_only ? nothing : gl_create_backend("Strata E2E UI Replay", W, H, atlas; vsync = false, hidden = true)
    gl_pix = cpu_only ? UInt32[] : Vector{UInt32}(undef, W * H)
    list = DrawList(16384)
    inp = InputState()
    ui = UIContext(atlas, inp)

    # Interactive state
    radio_sel = Ref(Int32(2))
    rlo = Ref(20.0f0); rhi = Ref(75.0f0)
    kval = Ref(42.5f0)
    pop_open = Ref(false)
    disabled_clicks = Ref(0)
    toggle_val = Ref(true)
    xs = collect(0.0:1.0:8.0)
    ys1 = [1.0, 2.2, 1.8, 3.1, 2.9, 4.2, 3.8, 4.6, 4.1]
    ys2 = [0.6, 1.1, 0.9, 1.7, 1.4, 2.2, 1.9, 2.5, 2.1]
    yerr = fill(0.3, 9)
    series = [
        PlotSeriesView(xs, ys1, rgba(56, 189, 248); label = "Channel A", y_err = yerr),
        PlotSeriesView(xs, ys2, rgba(52, 211, 153); label = "Channel B"),
    ]
    ps = PlotState()
    pcfg = PlotConfig(; title = "E2E Plot v4 Area + Error Band", x_label = "Time (s)", y_label = "Signal", kind = PLOT_AREA)
    cols = [TableColumn("Parameter"; width = 140.0f0), TableColumn("Value"; width = 100.0f0, mono = true)]
    row_data = [["Gain", "42.5 %"], ["Range", "20..75"], ["Mode", "Area"], ["Status", "OK"]]
    tst = TableState()
    cb = CodeBuffer("function step!(x)\n    return x + 1\nend")
    opts = ["Linear", "Area", "Step"]

    function render_e2e!(dt::Float32 = 0.016f0)
        reset!(list)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, Float32(W), Float32(H)), dt)
        begin_vstack!(ui; gap = 8.0f0, padding = Edges(12.0f0), weight = 1.0f0)
        begin_hstack!(ui; gap = 10.0f0, height = 34.0f0)
        ui_label!(ui, "Milestone 11 E2E UI Replay"; size_px = ui.theme.font_md, bold = true, weight = 1.0f0)
        ui_badge!(ui, "LIVE"; color = ui.theme.success)
        ui_badge!(ui, "PLOT v4"; color = ui.theme.accent)
        end_container!(ui)
        ui_separator!(ui; label = "Controls & Widgets")

        begin_hstack!(ui; gap = 12.0f0, weight = 1.0f0)
        begin_vstack!(ui; gap = 8.0f0, width = 320.0f0)
        ui_button!(ui, widget_id("e2e_tip_btn"), "Hover for Dwell Tooltip"; height = 34.0f0)
        ui_tooltip!(ui, widget_id("e2e_tip_btn"), "Dwell tooltip rendered cleanly with shadow"; delay_s = 0.35f0)
        begin_disabled!(ui, true)
        if ui_button!(ui, widget_id("e2e_dis_btn"), "Interlocked (Disabled)"; height = 32.0f0)
            disabled_clicks[] += 1
        end
        end_disabled!(ui)
        radio_sel[] = ui_radio_group!(ui, widget_id("e2e_radio"), opts, radio_sel[]; horizontal = true)
        rlo[], rhi[] = ui_range_slider!(ui, widget_id("e2e_range"), rlo[], rhi[], 0.0f0, 100.0f0; label = "Window")
        begin_hstack!(ui; gap = 14.0f0, height = 106.0f0)
        kval[] = ui_knob!(ui, widget_id("e2e_knob"), kval[], 0.0f0, 100.0f0; label = "Gain", units = "%", size = 64.0f0)
        begin_vstack!(ui; gap = 6.0f0, weight = 1.0f0)
        toggle_val[] = ui_toggle!(ui, widget_id("e2e_tog"), "Auto-Scale", toggle_val[])
        if ui_button!(ui, widget_id("e2e_pop_btn"), "Open Popover"; height = 32.0f0)
            pop_open[] = !pop_open[]
        end
        end_container!(ui)
        end_container!(ui)
        ui_text_wrapped!(ui, "Zero-allocation word-wrapped text cleanly flows inside fixed-width containers without clipping."; width = 300.0f0)
        end_container!(ui)

        begin_vstack!(ui; gap = 8.0f0, weight = 1.0f0)
        ui_plot!(ui, widget_id("e2e_plot"), ps, series, pcfg; height = 250.0f0, weight = 1.0f0)
        begin_hstack!(ui; gap = 10.0f0, height = 170.0f0)
        vis = begin_table!(ui, widget_id("e2e_tbl"), tst, cols, length(row_data); height = 170.0f0, weight = 1.0f0)
        for r in vis
            table_row!(ui, widget_id("e2e_tbl"), tst, r, row_data[r], cols)
        end
        end_table!(ui, length(row_data), vis)
        ui_code_editor!(ui, widget_id("e2e_code"), cb; syntax = SYNTAX_JULIA, height = 170.0f0, weight = 1.0f0)
        end_container!(ui)
        end_container!(ui)
        end_container!(ui)
        end_container!(ui)

        pop_anchor = widget_rect(ui, widget_id("e2e_pop_btn"))
        pop_open[] = begin_popover!(ui, widget_id("e2e_popover"), pop_anchor, pop_open[]; width = 220.0f0, height = 110.0f0)
        if pop_open[]
            ui_label!(ui, "Popover Settings"; size_px = ui.theme.font_sm, bold = true)
            ui_separator!(ui)
            ui_text_wrapped!(ui, "Click outside or press Esc to dismiss."; width = 196.0f0)
            end_popover!(ui)
        end
        end_frame!(ui, list)
        return nothing
    end

    @testset "E2E Synthetic InputState Replay" begin
        # Frames 1-2: warmup & steady-state zero-alloc check
        render_e2e!(0.016f0)
        render_e2e!(0.016f0)
        @test (@allocated render_e2e!(0.016f0)) == 0

        # Frame 3: disabled button suppresses click + cursor stays arrow
        dis_r = widget_rect(ui, widget_id("e2e_dis_btn"))
        inp.mouse_x = dis_r.x + 20.0f0; inp.mouse_y = dis_r.y + dis_r.h * 0.5f0
        inp.mouse_clicked = true
        render_e2e!(0.016f0)
        @test disabled_clicks[] == 0
        inp.mouse_clicked = false

        # Frames 4-5: hover dwell tooltip hidden at 0.10s, visible at 0.40s + CURSOR_HAND
        tip_r = widget_rect(ui, widget_id("e2e_tip_btn"))
        inp.mouse_x = tip_r.x + 20.0f0; inp.mouse_y = tip_r.y + tip_r.h * 0.5f0
        render_e2e!(0.10f0)
        @test ui_cursor(ui) == CURSOR_HAND
        @test ui.overlays.count == Int32(0)
        render_e2e!(0.40f0)
        @test ui.overlays.count >= Int32(1)

        # Frame 6-7: ui_knob! vertical drag
        kr = widget_rect(ui, widget_id("e2e_knob"))
        inp.mouse_x = kr.x + kr.w * 0.5f0; inp.mouse_y = kr.y + kr.h * 0.5f0
        inp.mouse_clicked = true; inp.mouse_down = true
        render_e2e!(0.016f0)
        @test ui_cursor(ui) == CURSOR_VRESIZE
        inp.mouse_clicked = false; inp.mouse_y -= 28.0f0
        render_e2e!(0.016f0)
        @test kval[] > 50.0f0
        inp.mouse_down = false
        render_e2e!(0.016f0)

        # Frame 8: Plot v4 legend click toggles series 1
        inp.mouse_x = ps.legend_rect.x + 12.0f0
        inp.mouse_y = ps.legend_rect.y + 4.0f0 + ps.legend_row_h * 0.5f0
        inp.mouse_clicked = true
        render_e2e!(0.016f0)
        inp.mouse_clicked = false
        @test (ps.hidden_mask & UInt64(1)) == UInt64(1)
        # Restore series 1 for final screenshot
        inp.mouse_clicked = true
        render_e2e!(0.016f0)
        inp.mouse_clicked = false
        @test ps.hidden_mask == UInt64(0)

        # Frame 9: Table column resize drag + CURSOR_HRESIZE
        push_id!(ui, Int32(widget_id("e2e_tbl").raw & 0x7fffffff))
        push_id!(ui, 1)
        hr = widget_rect(ui, Strata._scoped_id(ui, widget_id("tbl_hdr")))
        pop_id!(ui); pop_id!(ui)
        inp.mouse_x = hr.x + hr.w; inp.mouse_y = hr.y + hr.h * 0.5f0
        inp.mouse_clicked = true; inp.mouse_down = true
        render_e2e!(0.016f0)
        @test ui_cursor(ui) == CURSOR_HRESIZE
        inp.mouse_clicked = false; inp.mouse_x += 24.0f0
        render_e2e!(0.016f0)
        @test tst.col_widths[1] > 160.0f0
        inp.mouse_down = false

        # Frame 10: CodeBuffer Undo/Redo + Find + Popover open for final capture
        cb.cursor = cb.len
        inp.text_len = Int32(2); inp.text_buf[1] = UInt8(' '); inp.text_buf[2] = UInt8('#')
        code_buffer_handle_input!(cb, inp, true)
        inp.text_len = Int32(0)
        @test endswith(code_buffer_string(cb), "end #")
        @test code_buffer_undo!(cb) == true
        @test endswith(code_buffer_string(cb), "end")
        @test code_buffer_redo!(cb) == true
        @test code_buffer_undo!(cb) == true
        cb.cursor = Int32(0)
        @test code_buffer_find_next!(cb, "return") == true
        @test code_buffer_replace_all!(cb, "x + 1", "x + 2") == 1
        @test code_buffer_undo!(cb) == true
        table_select_row!(tst, 2)
        table_select_row!(tst, 4; range = true)
        @test table_is_row_selected(tst, 3) == true

        pop_open[] = true
        inp.mouse_x = tip_r.x + 20.0f0; inp.mouse_y = tip_r.y + tip_r.h * 0.5f0
        render_e2e!(0.40f0)

        # Render final frame on CPU and OpenGL 3.3 Core + export_plot_png!
        clear!(fb, ui.theme.bg)
        execute!(fb, list, atlas)
        @test export_png("build/e2e_cpu.png", fb) == true
        @test export_plot_png!("build/e2e_plot_export.png", series, pcfg, ps, atlas; width = 640, height = 380) == true

        if gl !== nothing
            execute!(gl, list, ui.theme.bg)
            gl_finish!(gl)
            @test gl_read_framebuffer!(gl, gl_pix) == true
            @test export_png("build/e2e_gl.png", gl_pix, W, H) == true

            # Verify CPU vs GL mean brightness parity
            cpu_sum = sum(px -> Int((px >> 16) & 0xff) + Int((px >> 8) & 0xff) + Int(px & 0xff), fb.pixels) / (3.0 * W * H)
            gl_sum = sum(px -> Int((px >> 16) & 0xff) + Int((px >> 8) & 0xff) + Int(px & 0xff), gl_pix) / (3.0 * W * H)
            @test abs(cpu_sum - gl_sum) < 12.0
        end
    end

    gl !== nothing && gl_destroy!(gl)
    println("E2E UI replay passed -> build/e2e_cpu.png, build/e2e_plot_export.png")
end

run_e2e_ui_replay("--cpu-only" in ARGS)
