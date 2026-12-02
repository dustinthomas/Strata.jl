using Test
using Strata

@testset "M11-S4: Desktop Widgets (Separator, Badge, RadioGroup, RangeSlider, Popover, WrappedText)" begin
    atlas = empty_sdf_atlas()
    inp = InputState()
    ui = UIContext(atlas, inp)
    list = DrawList(4096)

    opts = ["Alpha", "Beta", "Gamma"]
    sel = Ref(Int32(1))
    rlo = Ref(0.2f0)
    rhi = Ref(0.8f0)
    pop_open = Ref(true)
    pop_btn_clicked = Ref(false)

    function render_widgets!(click_pop_btn::Bool = false)
        reset!(list)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 800.0f0, 600.0f0), 0.016f0)
        begin_vstack!(ui; gap = 6.0f0, padding = Edges(10.0f0), weight = 1.0f0)
        ui_separator!(ui; label = "Section")
        ui_separator!(ui; vertical = true)
        ui_badge!(ui, "LIVE"; color = ui.theme.success)
        sel[] = ui_radio_group!(ui, widget_id("m11_radio"), opts, sel[])
        rlo[], rhi[] = ui_range_slider!(ui, widget_id("m11_range"), rlo[], rhi[], 0.0f0, 1.0f0; label = "Band")
        ui_text_wrapped!(ui, "Strata renders zero-allocation desktop interfaces cleanly across CPU and OpenGL backends."; width = 180.0f0)
        end_container!(ui)
        anchor = Rect(20.0f0, 20.0f0, 100.0f0, 32.0f0)
        pop_open[] = begin_popover!(ui, widget_id("m11_pop"), anchor, pop_open[]; width = 220.0f0, height = 120.0f0)
        if pop_open[]
            if ui_button!(ui, widget_id("m11_pop_ok"), "Inside Popover")
                pop_btn_clicked[] = true
            end
            end_popover!(ui)
        end
        end_frame!(ui, list)
    end

    # Warmup frames
    render_widgets!()
    render_widgets!()
    @test length(list) > 0
    @test widget_rect(ui, widget_id("m11_pop")).w ≈ 220.0f0

    # Radio click on option 2
    r2 = widget_rect(ui, WidgetID(widget_id("m11_radio").raw ⊻ (UInt64(2) * 0x9e3779b97f4a7c15)))
    @test r2.w > 0.0f0
    pop_open[] = false
    render_widgets!()
    inp.mouse_x = r2.x + 10.0f0
    inp.mouse_y = r2.y + r2.h * 0.5f0
    inp.mouse_clicked = true
    render_widgets!()
    @test sel[] == Int32(2)
    inp.mouse_clicked = false

    # Range slider drag on hi thumb
    rr = widget_rect(ui, widget_id("m11_range"))
    @test rr.w > 0.0f0
    tx0 = rr.x + 8.0f0
    tw = rr.w - 16.0f0
    inp.mouse_x = tx0 + tw * 0.8f0
    inp.mouse_y = rr.y + rr.h - 12.0f0
    inp.mouse_clicked = true
    inp.mouse_down = true
    render_widgets!()
    inp.mouse_clicked = false
    inp.mouse_x = tx0 + tw * 0.6f0
    render_widgets!()
    @test rhi[] < 0.7f0
    @test rhi[] >= rlo[]
    inp.mouse_down = false
    render_widgets!()

    # Popover outside click & Escape dismissal
    pop_open[] = true
    render_widgets!()
    @test pop_open[] == true
    inp.mouse_x = 700.0f0
    inp.mouse_y = 500.0f0
    inp.mouse_clicked = true
    render_widgets!()
    @test pop_open[] == false
    inp.mouse_clicked = false

    pop_open[] = true
    render_widgets!()
    inp.last_key = KEY_ESCAPE
    render_widgets!()
    @test pop_open[] == false
    inp.last_key = Int32(0)

    # Zero steady-state allocations
    pop_open[] = false
    render_widgets!()
    alloc = @allocated render_widgets!()
    @test alloc == 0

    # Disabled scope + multi-byte UTF-8 wrapped text
    reset!(list)
    begin_frame!(ui, Rect(0.0f0, 0.0f0, 400.0f0, 300.0f0), 0.016f0)
    begin_vstack!(ui; gap = 4.0f0)
    begin_disabled!(ui, true)
    ui_separator!(ui; label = "Locked")
    ui_badge!(ui, "OFF")
    @test ui_radio_group!(ui, widget_id("m11_dis_rad"), opts, Int32(1)) == Int32(1)
    @test ui_range_slider!(ui, widget_id("m11_dis_rng"), 0.2f0, 0.8f0, 0.0f0, 1.0f0) == (0.2f0, 0.8f0)
    end_disabled!(ui)
    ui_text_wrapped!(ui, "ΔT=25.0°C…ΔP=1.2e-6Torr"; width = 60.0f0)
    end_container!(ui)
    end_frame!(ui, list)
    @test length(list) > 0
end
