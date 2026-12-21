# Cross-renderer visual checks for the responsive UI. No stored image updates.
using Strata
using Test
include(joinpath(@__DIR__, "..", "examples", "responsive", "dashboard.jl"))

include(joinpath(@__DIR__, "..", "examples", "meridian", "dashboard.jl"))

include(joinpath(@__DIR__, "..", "examples", "fab", "tables.jl"))

include(joinpath(@__DIR__, "..", "examples", "motion", "dock.jl"))

const MATRIX_WINDOWS = ((480, 800, 1), (1440, 900, 2), (1920, 1080, 3), (2560, 1440, 4))
const MATRIX_DENSITIES = (DENSITY_COMPACT, DENSITY_STANDARD, DENSITY_COMFORTABLE, DENSITY_TOUCH)
const MATRIX_SCALES = (1f0, 1.25f0, 1.5f0, 2f0)

function check_relay_layout(ui, cols, w, h)
    pause = widget_rect(ui, widget_id("pause"))
    @test pause.x + pause.w <= w
    @test pause.h == density_metrics(ui).button_h
    first = widget_rect(ui, widget_id(1))
    @test 0 <= first.x && pause.y + pause.h <= first.y < h
    for i in eachindex(RELAY_CHANNELS)
        card = widget_rect(ui, widget_id(i))
        @test card.w == first.w && card.h > 0 && card.x + card.w <= w
        if i > cols
            above = widget_rect(ui, widget_id(i - cols))
            @test card.x == above.x && card.y >= above.y + above.h
        end
        if mod1(i, cols) != 1
            prev = widget_rect(ui, widget_id(i - 1))
            @test card.x >= prev.x + prev.w && card.y == prev.y
        end
        for key in ("inspect", "trace")
            item = widget_rect(ui, widget_id(i, widget_id(key)))
            @test item.w > 0 && item.h > 0
            @test card.x <= item.x && item.x + item.w <= card.x + card.w + 0.01f0
            @test card.y <= item.y && item.y + item.h <= card.y + card.h + 0.01f0
        end
    end
end

function raster_pair(list, atlas, bg, w, h, sx, sy)
    cpu, tiled = Framebuffer(w, h), Framebuffer(w, h)
    clear!(cpu, bg)
    clear!(tiled, bg)
    work = TileWork(tiled; ntiles = 4)
    execute!(cpu, list, atlas, sx, sy)
    execute_tiled!(tiled, list, atlas, work, sx, sy)
    @test cpu.pixels == tiled.pixels
    @test count(!=(cpu.pixels[1]), cpu.pixels) > w * h ÷ 8
    return cpu
end

function gl_comparison(gl, list, bg, w, h, pixels)
    execute!(gl, list, bg)
    gl_finish!(gl)
    @test gl_read_framebuffer!(gl, pixels)
    # Use actual drawable dimensions on Retina and fractional-scale desktops.
    dw, dh = Int(gl.drawable_width), Int(gl.drawable_height)
    ref = Framebuffer(dw, dh)
    clear!(ref, bg)
    execute!(ref, list, gl.atlas, Float32(dw / w), Float32(dh / h))
    # Antialiasing and blending differ. Compare visible RGB channels.
    delta = 0
    for i in eachindex(pixels)
        a, b = pixels[i], ref.pixels[i]
        for shift in (0, 8, 16)
            delta += abs(Int((a >> shift) & 0xff) - Int((b >> shift) & 0xff))
        end
    end
    @test count(!=(pixels[1]), pixels) > dw * dh ÷ 8
    return delta / (3 * dw * dh)
end

function meridian_case!(ui, list, w, h, density, light)
    app, metrics = Meridian(), AppMetrics()
    app.dark, app.density = !light, density
    for _ in 1:2
        build_meridian!(list, app, ui, w, h, metrics)
    end
    @test (@allocated build_meridian!(list, app, ui, w, h, metrics)) == 0
    page = widget_rect(ui, widget_id("page"))
    @test page.w == min(1860f0, w - (w < 980 ? 24f0 : w < 1600 ? 64f0 : w < 2240 ? 96f0 : 128f0))
    @test 2 * page.x + page.w == w
    @test widget_rect(ui, widget_id("body")).y > page.y
    cols = w == 480 ? 2 : 4
    for i in 1:4
        card = widget_rect(ui, widget_id(i, widget_id("metric")))
        week = widget_rect(ui, widget_id(i, widget_id("week")))
        @test 0 <= card.x <= week.x < week.x + week.w <= card.x + card.w <= w
        @test card.y <= week.y < week.y + week.h <= card.y + card.h
        if i > cols
            above = widget_rect(ui, widget_id(i - cols, widget_id("metric")))
            @test card.x == above.x && card.y >= above.y + above.h
        elseif i > 1
            prev = widget_rect(ui, widget_id(i - 1, widget_id("metric")))
            @test card.x >= prev.x + prev.w && card.y == prev.y
        end
    end
    first_day = widget_rect(ui, widget_id(1, widget_id("date")))
    last_day = widget_rect(ui, widget_id(7, widget_id("date")))
    @test 0 <= first_day.x < last_day.x < last_day.x + last_day.w <= w
    @test first_day.y == last_day.y
    @test first_day.y + first_day.h <= widget_rect(ui, widget_id(1, widget_id("metric"))).y
    chart = widget_rect(ui, widget_id("power"))
    site = widget_rect(ui, widget_id(1, widget_id("site")))
    @test w >= 980 ? site.x >= chart.x + chart.w : site.y >= chart.y + chart.h
    return cols
end

const STATUS_OPTIONS = ["All statuses", "Active", "Idle", "Maintenance", "Offline"]
const VALIDATION = "Enter an equipment identifier before requesting a maintenance window."

function equipment_frame!(ui, list, w, h, density, field, state, columns, rows)
    reset!(list)
    begin_frame!(ui, Rect(0f0, 0f0, w, h), 0.016f0)
    set_density!(ui, density)
    begin_panel!(ui, "Operations"; padding = Edges(20f0), gap = 12f0)
    begin_responsive_grid!(ui; min_column_width = 300f0, max_columns = 3, gap = 12f0)
    begin_grid_cell!(ui; span = 2, id = widget_id("request"))
    begin_vstack!(ui; gap = 6f0, align = ALIGN_START)
    ui_text_input!(ui, widget_id("identifier"), field; placeholder = "Equipment ID", width = 280f0)
    ui_text_wrapped!(ui, VALIDATION; width = 280f0, size_px = 16f0, color = ui.theme.accent)
    end_container!(ui)
    end_container!(ui)
    begin_grid_cell!(ui; id = widget_id("summary"), gap = 6f0)
    ui_label!(ui, "Maintenance queue"; bold = true)
    ui_label!(ui, "32 active  /  32 idle"; color = ui.theme.text_muted)
    end_container!(ui)
    end_container!(ui)
    begin_hstack!(ui; gap = 8f0)
    ui_label!(ui, "Equipment"; bold = true, size_px = 22f0, weight = 1f0)
    ui_button!(ui, widget_id("filters"), "Filters")
    end_container!(ui)
    tid = widget_id("equipment")
    visible = begin_table!(ui, tid, state, columns, length(rows); height = 320f0)
    for i in visible
        table_row!(ui, tid, state, i, rows[i], columns)
    end
    end_table!(ui, length(rows), visible)
    end_container!(ui)
    anchor = widget_rect(ui, widget_id("filters"))
    if begin_popover!(ui, widget_id("menu"), anchor, true; width = 200f0, height = 130f0)
        ui_label!(ui, "Status"; bold = true)
        ui_dropdown!(ui, widget_id("active"), Int32(1), STATUS_OPTIONS; width = 172f0)
        end_popover!(ui)
    end
    end_frame!(ui, list)
end

function equipment_case!(ui, list, w, h, density)
    field, state = TextBuffer(""; capacity = 64), TableState()
    columns = [TableColumn("Equipment"; width = 262f0), TableColumn("Status"; width = 110f0)]
    rows = [["Temperature control module $i", isodd(i) ? "Active" : "Idle"] for i in 1:64]
    for _ in 1:3
        equipment_frame!(ui, list, w, h, density, field, state, columns, rows)
    end
    @test (@allocated equipment_frame!(ui, list, w, h, density, field, state, columns, rows)) == 0
    menu = widget_rect(ui, widget_id("menu"))
    snapshot = AccessibilitySnapshot()
    accessibility_snapshot!(snapshot, ui)
    @test (@allocated accessibility_snapshot!(snapshot, ui)) == 0
    @test snapshot[1].role == ROLE_DIALOG && snapshot[1].bounds == menu
    @test snapshot[length(snapshot)].id == widget_id("active")
    item = widget_rect(ui, widget_id("active"))
    filter = widget_rect(ui, widget_id("filters"))
    input = widget_rect(ui, widget_id("identifier"))
    table = widget_rect(ui, widget_id("equipment"))
    request = widget_rect(ui, widget_id("request"))
    summary = widget_rect(ui, widget_id("summary"))
    if w == 480
        @test summary.x == request.x && summary.y == request.y + request.h + 12f0
    else
        @test summary.y == request.y && summary.x ≈ request.x + request.w + 12f0
        @test request.w ≈ 2 * summary.w + 12f0
    end
    @test summary.y + summary.h <= filter.y
    @test 0 <= menu.x <= item.x < item.x + item.w <= menu.x + menu.w <= w
    @test filter.y + filter.h <= menu.y <= item.y < item.y + item.h <= menu.y + menu.h <= h
    message = only(n for n in @view(ui.layout.nodes[1:ui.layout.count]) if n.kind == Strata.NODE_TEXT_WRAPPED)
    @test input.y + input.h <= message.rect.y
    @test message.rect.h >= 2 * 16f0 * 1.3f0
    @test message.rect.y + message.rect.h <= filter.y < filter.y + filter.h <= table.y
    @test message.rect.x + message.rect.w <= w
    @test 0 <= table.x < table.x + table.w <= w && table.h > 0
    @test is_focused(ui, widget_id("active"))
    ui.input.last_key = KEY_RETURN
    equipment_frame!(ui, list, w, h, density, field, state, columns, rows)
    ui.input.last_key = KEY_END
    @test (@allocated equipment_frame!(ui, list, w, h, density, field, state, columns, rows)) == 0
    drop = ui.overlays.prev_items[2]
    @test drop.kind == OVERLAY_DROPDOWN && drop.selected == drop.str_count > 0
    @test 0 <= drop.rect.x < drop.rect.x + drop.rect.w <= w
    @test 0 <= drop.rect.y < drop.rect.y + drop.rect.h <= h
    return length(columns)
end

function relay_case!(ui, list, w, h, cols, density)
    app = RelayDashboard()
    app.density = density
    metrics = AppMetrics()
    step_relay!(app, ui.input, 0.125f0, w, h)
    build_relay!(list, app, ui, w, h, metrics)
    build_relay!(list, app, ui, w, h, metrics)
    @test (@allocated build_relay!(list, app, ui, w, h, metrics)) == 0
    check_relay_layout(ui, cols, w, h)
    return cols
end

function fab_case!(ui, list, w, h, density, light)
    app, metrics = FabApp(!light, density), AppMetrics()
    for _ in 1:3
        build_fab!(list, app, ui, w, h, metrics)
    end
    @test (@allocated build_fab!(list, app, ui, w, h, metrics)) == 0
    top = widget_rect(ui, widget_id("tools"))
    bottom = widget_rect(ui, widget_id("lots"))
    @test 0 <= top.y < top.y + top.h <= bottom.y < bottom.y + bottom.h <= h
    for (t, row) in ((app.equipment, 2), (app.lots, 1))
        name = table_cell_rect(t, row, 1)
        status = table_cell_rect(t, row, 2)
        @test name.h > 0 && name.x + name.w <= status.x < status.x + status.w <= w
        @test isapprox(status.w, t.columns[2].width; atol = 0.001f0)
        if w == 480
            point = Vec2(name.x + 4f0, name.y + 4f0)
            ui.input.mouse_x, ui.input.mouse_y = point.x, point.y
            ui.input.wheel_x = -40f0
            build_fab!(list, app, ui, w, h, metrics)
            reset_frame_input!(ui.input)
            @test table_cell_rect(t, row, 1) == name
            @test table_cell_rect(t, row, 2).w == 0f0
        end
        action = table_cell_rect(t, row, 6)
        heading = table_cell_rect(t, 0, 6)
        @test 0 <= action.x < action.x + action.w <= w
        @test isapprox(action.w, t.columns[6].width; atol = 0.001f0)
        @test (heading.x, heading.w) == (action.x, action.w)
        @test heading.y + heading.h <= action.y
    end
    @test (@allocated build_fab!(list, app, ui, w, h, metrics)) == 0
    return length(app.lots.columns)
end

const MATRIX_SURFACES = (
    (SURFACE_BACKGROUND, "Background"), (SURFACE_CARD, "Content card"),
    (SURFACE_INSET, "Inset"), (SURFACE_TOOLBAR, "Toolbar"),
    (SURFACE_INTERACTIVE, "Interactive card"), (SURFACE_SELECTED, "Selected card"),
    (SURFACE_POPUP, "Popup"), (SURFACE_MODAL, "Modal"),
    (SURFACE_FLOATING_NAV, "Floating navigation"),
)

function surfaces_frame!(ui, list, w, h, density, cols)
    reset!(list)
    begin_frame!(ui, Rect(0f0, 0f0, w, h), 0.016f0)
    set_density!(ui, density)
    begin_vstack!(ui; padding = Edges(20f0), gap = cols == 1 ? 12f0 : 16f0)
    for first in 1:cols:length(MATRIX_SURFACES)
        begin_hstack!(ui; gap = 16f0, height = cols == 1 ? 66f0 : 160f0)
        for i in first:first+cols-1
            role, label = MATRIX_SURFACES[i]
            begin_glass_panel!(ui, surface_style(ui, role); weight = 1f0, id = widget_id(i))
            ui_label!(ui, label; bold = true)
            end_container!(ui)
        end
        end_container!(ui)
    end
    begin_hstack!(ui; gap = 8f0)
    ui_button!(ui, widget_id("pin"), "Pinned"; variant = VARIANT_SECONDARY, selected = true)
    ui_button!(ui, widget_id("fix"), "Fix"; invalid = true)
    ui_icon_button!(ui, widget_id("save"), ICON_SAVE, "Saving"; loading = true, min_w = 110f0)
    ui_icon_button!(ui, widget_id("lock"), ICON_LOCK; disabled = true)
    end_container!(ui)
    end_container!(ui)
    end_frame!(ui, list)
end

function surfaces_case!(ui, list, w, h, density)
    cols = w < 800f0 ? 1 : 3
    surfaces_frame!(ui, list, w, h, density, cols)
    @test (@allocated surfaces_frame!(ui, list, w, h, density, cols)) == 0
    for i in eachindex(MATRIX_SURFACES)
        r = widget_rect(ui, widget_id(i))
        @test 0 <= r.x < r.x + r.w <= w
        @test 0 <= r.y < r.y + r.h <= h
        @test r.w >= 240 && r.h >= 60
        if i > cols
            prev = widget_rect(ui, widget_id(i - cols))
            @test prev.y + prev.h < r.y
        end
    end
    lock = widget_rect(ui, widget_id("lock"))
    @test 0 < lock.x + lock.w <= w && 0 < lock.y + lock.h <= h
    @test ui.focus.focus_count == 2
    return cols
end

function motion_case!(ui, list, w, h, density)
    app = MotionDock()
    set_density!(ui, density)
    pitch = dock_pitch(ui, w)
    for _ in 1:32
        dock_frame!(list, app, ui, w, h, 0.016f0)
    end
    @test !ui_needs_redraw(ui)
    ui.input.mouse_y = h * 0.5f0
    # Rapid reversals, including the shared edge between adjacent slots.
    for i in (2, 3, 2, 3, 4, 3)
        slot = dock_slot(w, h, i, pitch)
        ui.input.mouse_x = slot.x
        before = app.poses[i].value
        @test dock_frame!(list, app, ui, w, h, 0f0) == i
        @test app.poses[i].value == before
        @test (@allocated dock_frame!(list, app, ui, w, h, 0.016f0)) == 0
        @test ui_needs_redraw(ui)
    end
    for _ in 1:20
        dock_frame!(list, app, ui, w, h, 0.016f0)
    end
    @test !ui_needs_redraw(ui)
    @test count(p -> p.value.scale > 1f0, app.poses) == 1
    @test app.poses[3].value.scale == 1.32f0
    ui.input.last_key = KEY_SPACE
    ui.input.mouse_x = dock_slot(w, h, 4, pitch).x + 5f0
    @test dock_frame!(list, app, ui, w, h, 0.016f0) == 4
    @test !ui_needs_redraw(ui) && app.poses[3].value.scale == 1f0
    ui.input.mouse_x = w * 0.5f0
    dock_frame!(list, app, ui, w, h, 0.016f0)
    ui.input.last_key = 0
    @test ui_needs_redraw(ui)
    return length(DOCK_TOOLS)
end

function matrix_case(scene, atlas, gl, w, h, cols, density, scale, light, out, report)
    ui = UIContext(atlas, InputState(); theme = light ? light_theme() : default_theme())
    list = DrawList(32768)
    wf, hf = Float32(w), Float32(h)
    cols = if scene == "motion"
        motion_case!(ui, list, wf, hf, density)
    elseif scene == "relay"
        relay_case!(ui, list, wf, hf, cols, density)
    elseif scene == "surfaces"
        surfaces_case!(ui, list, wf, hf, density)
    elseif scene == "fab"
        fab_case!(ui, list, wf, hf, density, light)
    elseif scene == "meridian"
        meridian_case!(ui, list, wf, hf, density, light)
    else
        equipment_case!(ui, list, wf, hf, density)
    end
    dw, dh = round(Int, w * scale), round(Int, h * scale)
    fb = raster_pair(list, atlas, ui.theme.bg, dw, dh, scale, scale)
    theme = light ? "light" : "dark"
    name = "$(scene)-$(w)-$(density)-$(theme)-$(scale)x"
    err = ""
    if gl !== nothing
        pixels = UInt32[]
        mae = gl_comparison(gl, list, ui.theme.bg, w, h, pixels)
        @test mae < 5
        err = string(round(mae; digits = 3))
        if out !== nothing
            @test export_png(joinpath(out, name * "-gl.png"), pixels, Int(gl.drawable_width), Int(gl.drawable_height))
        end
    end
    if out !== nothing
        @test export_png(joinpath(out, name * "-cpu.png"), fb)
    end
    println(report, scene, ',', w, ',', h, ',', cols, ',', density, ',', theme, ',', scale, ',', dw, ',', dh, ',', err)
end

function run_visual_matrix(; cpu_only = false, snapshots = false)
    atlas = Strata._load_app_atlas(AppConfig())
    atlas.loaded || error("A TrueType font is required for the matrix")
    dir = joinpath(@__DIR__, "..", "build", "ui_matrix")
    mkpath(dir)
    open(joinpath(dir, "results.csv"), "w") do report
        println(report, "scene,width,height,columns,density,theme,cpu_scale,cpu_width,cpu_height,gl_mean_rgb_error")
        @testset "Responsive visual matrix" begin
            for (row, (w, h, cols)) in enumerate(MATRIX_WINDOWS)
                gl = cpu_only ? nothing : gl_create_backend("UI matrix", w, h, atlas; hidden = true, vsync = false)
                try
                    for (col, density) in enumerate(MATRIX_DENSITIES), light in (false, true),
                        scene in ("relay", "meridian", "equipment", "fab", "surfaces", "motion")
                        scale = MATRIX_SCALES[mod1(row + col - 1, 4)]
                        @testset "$scene / $w × $h / $density / light=$light / $scale" begin
                            matrix_case(scene, atlas, gl, w, h, cols, density, scale, light,
                                        snapshots ? dir : nothing, report)
                        end
                    end
                finally
                    gl === nothing || gl_destroy!(gl)
                end
            end
        end
    end
end

run_visual_matrix(; cpu_only = "--cpu-only" in ARGS, snapshots = "--snapshots" in ARGS)
