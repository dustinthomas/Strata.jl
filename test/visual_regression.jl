using Test
using Strata
using Strata: draw_text!, draw_int!, draw_fixed2!

const GOLDEN_PATH = joinpath(@__DIR__, "golden", "primitives_v1.txt")
const GOLDEN_W = 320
const GOLDEN_H = 200
const BG_COLOR = rgba(12, 18, 32)

function build_golden_scene!(list::DrawList)::Nothing
    reset!(list)

    # Row 1: Core shapes + translucent overlap
    draw!(list, Rect(12.0f0, 12.0f0, 56.0f0, 36.0f0), Fill(rgba(220, 60, 60)))
    draw!(list, Rect(12.0f0, 12.0f0, 56.0f0, 36.0f0), Stroke(rgba(255, 220, 180), 2.0f0))

    draw!(list, RoundedRect(82.0f0, 12.0f0, 74.0f0, 42.0f0, 10.0f0), Fill(rgba(40, 180, 110)))
    draw!(list, RoundedRect(82.0f0, 12.0f0, 74.0f0, 42.0f0, 10.0f0), Stroke(rgba(210, 255, 230), 2.0f0))

    draw!(list, Circle(194.0f0, 34.0f0, 20.0f0), Fill(rgba(56, 189, 248)))
    draw!(list, Circle(194.0f0, 34.0f0, 20.0f0), Stroke(rgba(248, 250, 252), 2.0f0))
    draw!(list, Circle(210.0f0, 40.0f0, 18.0f0), Fill(rgba(244, 114, 182, 160)))

    # Scissor clipping check: overflowing RoundedRect must clip strictly inside (230..300, 12..72)
    set_clip!(list, 230.0f0, 12.0f0, 70.0f0, 60.0f0)
    draw!(list, RoundedRect(220.0f0, 8.0f0, 92.0f0, 80.0f0, 12.0f0), Fill(rgba(251, 146, 60)))
    reset_clip!(list)

    # Row 2: Anti-aliased diagonal Line, Triangle, and 5x7 text/numeric glyphs
    draw!(list, Line(Vec2(14.0f0, 64.0f0), Vec2(120.0f0, 98.0f0)), Stroke(rgba(250, 204, 21), 3.0f0))

    tri = Triangle(Vec2(138.0f0, 64.0f0), Vec2(196.0f0, 72.0f0), Vec2(162.0f0, 106.0f0))
    draw!(list, tri, Fill(rgba(167, 139, 250, 210)))
    draw!(list, tri, Stroke(rgba(248, 250, 252), 1.5f0))

    draw_text!(list, 14.0f0, 112.0f0, "STRATA", 2.0f0, rgba(248, 250, 252))
    draw_int!(list, 14.0f0, 132.0f0, Int32(-42), 2.0f0, rgba(52, 211, 153))
    draw_fixed2!(list, 68.0f0, 132.0f0, 3.14f0, 2.0f0, rgba(56, 189, 248))

    # Row 3: Composite widgets via multiple dispatch
    pstyle = DrawPanelStyle(rgba(30, 41, 59, 235), rgba(71, 85, 105), rgba(226, 232, 240), 1.5f0, 8.0f0)
    bstyle = DrawButtonStyle(rgba(37, 99, 235), rgba(59, 130, 246), rgba(29, 78, 216), rgba(147, 197, 253), rgba(248, 250, 252), 6.0f0)
    pbstyle = DrawProgressBarStyle(rgba(15, 23, 42), rgba(52, 211, 153), rgba(71, 85, 105), 5.0f0)

    draw!(list, DrawPanel(Rect(12.0f0, 154.0f0, 140.0f0, 38.0f0), "PANEL"), pstyle)
    draw!(list, DrawButton(Rect(160.0f0, 154.0f0, 66.0f0, 38.0f0), "GO", true, false), bstyle)
    draw!(list, DrawProgressBar(Rect(234.0f0, 158.0f0, 74.0f0, 14.0f0), 0.65f0), pbstyle)
    draw!(list, DrawCrosshair(Vec2(272.0f0, 184.0f0), 12.0f0, 4.0f0), Stroke(rgba(56, 189, 248), 1.5f0))
    return nothing
end

function compute_frame_metrics(pixels::Vector{UInt32}, bg_argb::UInt32)
    h = UInt64(0xcbf29ce484222325)
    prime = UInt64(0x100000001b3)
    non_bg = Int64(0)
    sum_r = UInt64(0)
    sum_g = UInt64(0)
    sum_b = UInt64(0)

    @inbounds for px in pixels
        if px != bg_argb
            non_bg += 1
        end
        sum_r += UInt64((px >> 16) & 0xff)
        sum_g += UInt64((px >> 8) & 0xff)
        sum_b += UInt64(px & 0xff)
        for shift in (0, 8, 16, 24)
            h = xor(h, UInt64((px >> shift) & 0xff)) * prime
        end
    end

    return (
        width = GOLDEN_W,
        height = GOLDEN_H,
        fnv1a64 = "0x" * string(h; base = 16, pad = 16),
        non_bg = non_bg,
        sum_r = sum_r,
        sum_g = sum_g,
        sum_b = sum_b,
    )
end

function write_golden(path::String, m)::Nothing
    mkpath(dirname(path))
    open(path, "w") do io
        println(io, "width=", m.width)
        println(io, "height=", m.height)
        println(io, "fnv1a64=", m.fnv1a64)
        println(io, "non_bg=", m.non_bg)
        println(io, "sum_r=", m.sum_r)
        println(io, "sum_g=", m.sum_g)
        println(io, "sum_b=", m.sum_b)
    end
    return nothing
end

function read_golden(path::String)::Dict{String, String}
    d = Dict{String, String}()
    for line in eachline(path)
        parts = split(strip(line), '='; limit = 2)
        if length(parts) == 2
            d[String(parts[1])] = String(parts[2])
        end
    end
    return d
end

let
    list = DrawList(512)
    fb_seq = Framebuffer(GOLDEN_W, GOLDEN_H)
    fb_tiled = Framebuffer(GOLDEN_W, GOLDEN_H)
    atlas = empty_sdf_atlas()
    work = TileWork(fb_tiled; ntiles = 4)

    build_golden_scene!(list)

    # Warmup once before checking steady-state 0 allocations
    clear!(fb_seq, BG_COLOR)
    execute!(fb_seq, list)

    clear!(fb_seq, BG_COLOR)
    alloc_exec = @allocated execute!(fb_seq, list)

    clear!(fb_tiled, BG_COLOR)
    execute_tiled!(fb_tiled, list, atlas, work)

    bg_argb = BG_COLOR.argb | 0xff000000
    metrics = compute_frame_metrics(fb_seq.pixels, bg_argb)

    if "--update-golden" in ARGS
        write_golden(GOLDEN_PATH, metrics)
        println("Updated golden checksum at ", GOLDEN_PATH, ": ", metrics)
    else
        @testset "Golden Visual Regression Gate" begin
            @test isfile(GOLDEN_PATH)
            @test alloc_exec == 0
            @test fb_seq.pixels == fb_tiled.pixels

            # Clipping sentinel pixels outside clip rect (230..300, 12..72) must stay background
            px(x, y) = fb_seq.pixels[y * GOLDEN_W + x + 1]
            @test px(225, 20) == bg_argb
            @test px(260, 80) == bg_argb
            @test px(260, 40) != bg_argb

            expected = read_golden(GOLDEN_PATH)
            @test expected["width"] == string(metrics.width)
            @test expected["height"] == string(metrics.height)
            @test expected["fnv1a64"] == metrics.fnv1a64
            @test expected["non_bg"] == string(metrics.non_bg)
            @test expected["sum_r"] == string(metrics.sum_r)
            @test expected["sum_g"] == string(metrics.sum_g)
            @test expected["sum_b"] == string(metrics.sum_b)
        end
    end
end

const TEXT_ALIGN_GOLDEN_PATH = joinpath(@__DIR__, "golden", "text_align_v1.txt")

let
    # Pin the bundled fonts (no system-font lookup, no disk cache) so the golden
    # is identical on Linux, Windows and macOS; system fonts differ per OS.
    ta_font_dir = joinpath(@__DIR__, "..", "assets", "fonts")
    ta_atlas = load_sdf_font(
        normpath(joinpath(ta_font_dir, "DejaVuSans.ttf"));
        base_px = 36, atlas_size = 1024,
        mono_path = normpath(joinpath(ta_font_dir, "DejaVuSansMono.ttf")),
        bold_path = normpath(joinpath(ta_font_dir, "DejaVuSans.ttf")),
        use_cache = false,
    )
    ta_ui = UIContext(ta_atlas, InputState())
    ta_list = DrawList(2048)
    ta_fb = Framebuffer(GOLDEN_W, GOLDEN_H)
    tb = TextBuffer("Align")

    function _render_ta_golden!()
        reset!(ta_list)
        begin_frame!(ta_ui, Rect(0.0f0, 0.0f0, Float32(GOLDEN_W), Float32(GOLDEN_H)), 0.016f0)
        begin_vstack!(ta_ui; gap = 6.0f0, padding = Edges(8.0f0))
        ui_label!(ta_ui, "Start"; text_align = TEXT_START)
        ui_label!(ta_ui, "Center"; text_align = TEXT_CENTER)
        ui_label!(ta_ui, "End"; text_align = TEXT_END)
        ui_button!(ta_ui, widget_id("g_ta_b1"), "Left"; icon = ICON_PLAY, min_w = 180.0f0, height = 32.0f0, text_align = TEXT_START)
        ui_button!(ta_ui, widget_id("g_ta_b2"), "Right"; icon = ICON_SAVE, min_w = 180.0f0, height = 32.0f0, text_align = TEXT_END)
        ui_text_input!(ta_ui, widget_id("g_ta_ti"), tb; width = 180.0f0, height = 30.0f0, text_align = TEXT_END)
        end_container!(ta_ui)
        end_frame!(ta_ui, ta_list)
    end

    _render_ta_golden!()
    clear!(ta_fb, BG_COLOR)
    execute!(ta_fb, ta_list, ta_atlas)
    alloc_ta = @allocated begin
        clear!(ta_fb, BG_COLOR)
        execute!(ta_fb, ta_list, ta_atlas)
    end
    bg_argb = BG_COLOR.argb | 0xff000000
    ta_metrics = compute_frame_metrics(ta_fb.pixels, bg_argb)

    if "--update-golden" in ARGS
        write_golden(TEXT_ALIGN_GOLDEN_PATH, ta_metrics)
        println("Updated golden checksum at ", TEXT_ALIGN_GOLDEN_PATH, ": ", ta_metrics)
    else
        @testset "TextAlign Golden Visual Regression Gate" begin
            @test isfile(TEXT_ALIGN_GOLDEN_PATH)
            @test alloc_ta == 0
            expected = read_golden(TEXT_ALIGN_GOLDEN_PATH)
            @test expected["width"] == string(ta_metrics.width)
            @test expected["height"] == string(ta_metrics.height)
            @test expected["fnv1a64"] == ta_metrics.fnv1a64
            @test expected["non_bg"] == string(ta_metrics.non_bg)
            @test expected["sum_r"] == string(ta_metrics.sum_r)
            @test expected["sum_g"] == string(ta_metrics.sum_g)
            @test expected["sum_b"] == string(ta_metrics.sum_b)
        end
    end
end
