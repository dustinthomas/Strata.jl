# Benchmark for CPU Raster Layer Cache (Issue #80):
#   1. Scroll (1280x720 DPR 1, virtualized 500-row table scrolling 36 px/frame)
#   2. Drawer open / slide (420x720 glass/shadow drawer sliding over 1280x720 table)
#   3. Search re-filter (500 -> 200 -> 40 -> 8 -> 0 -> 500 rows)
#   4. Shadow/Glow focus toggle (500x400 card)
#
# Reports p50 / p95 / max ms, steady-state allocations, and pixel mismatch vs execute!.

using Strata

const W = 1280
const H = 720

function _pct(sorted_ms::Vector{Float64}, q::Float64)::Float64
    n = length(sorted_ms)
    idx = clamp(ceil(Int, n * q), 1, n)
    return sorted_ms[idx]
end

function _build_scroll_table!(dl::DrawList, atlas::SDFFontAtlas, nrows::Int, sy::Float32)
    reset!(dl)
    draw!(dl, Rect(0f0, 0f0, Float32(W), Float32(H)), Fill(rgba(12, 18, 32)))
    draw!(dl, Rect(16f0, 16f0, Float32(W - 32), 36f0), Fill(rgba(22, 32, 54)))
    draw_sdf_text!(dl, atlas, 28f0, 36f0, "Telemetry Table (500 rows)", 16f0, rgba(235, 240, 250))
    set_clip!(dl, 16f0, 56f0, Float32(W - 32), Float32(H - 72))
    begin_scroll_hint!(dl, UInt32(101), Rect(16f0, 56f0, Float32(W - 32), Float32(H - 72)), 0f0, sy)
    for r in 0:(nrows - 1)
        ry = 60f0 + Float32(r) * 28f0 - sy
        (ry + 28f0 < 54f0 || ry > Float32(H)) && continue
        bg = (r % 2 == 0) ? rgba(24, 34, 56) : rgba(20, 28, 46)
        draw!(dl, Rect(20f0, ry, Float32(W - 40), 24f0), Fill(bg))
        draw_sdf_text!(dl, atlas, 32f0, ry + 17f0, "CH-01  Pressure  1.23e-7 Torr  OK", 14f0, rgba(215, 226, 245))
    end
    end_scroll_hint!(dl, UInt32(101))
    reset_clip!(dl)
end

function _build_drawer!(dl::DrawList, atlas::SDFFontAtlas, tag::Int)
    reset!(dl)
    draw!(dl, Rect(0f0, 0f0, 420f0, Float32(H)), Fill(rgba(26, 36, 58)))
    draw!(dl, Rect(0f0, 0f0, 2f0, Float32(H)), Fill(rgba(80, 150, 230)))
    draw_sdf_text!(dl, atlas, 20f0, 36f0, "Inspector Drawer", 18f0, rgba(245, 248, 255))
    for k in 0:5
        cy = 64f0 + Float32(k) * 96f0
        draw!(dl, DropShadow(16f0, cy, 388f0, 80f0, 8f0, 8f0, 0f0, 2f0, 3f0, true), Fill(rgba(0, 0, 0, 100)))
        draw!(dl, RoundedRect(16f0, cy, 388f0, 80f0, 8f0), Fill(rgba(36, 48, 76)))
        c = ((tag + k) % 2 == 0) ? rgba(70, 150, 230) : rgba(220, 130, 60)
        draw!(dl, Rect(28f0, cy + 46f0, 120f0, 16f0), Fill(c))
        draw_sdf_text!(dl, atlas, 28f0, cy + 30f0, "Channel Metric", 14f0, rgba(230, 238, 250))
    end
end

function run_benchmarks()
    atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
    fb_c = Framebuffer(W, H)
    fb_r = Framebuffer(W, H)
    cache = LayerCache(fb_c)
    list = DrawList(4096)

    println("=== Strata Layer Cache Benchmarks (1280x720 DPR=1) ===")

    # 1. Scroll (60 frames, 36 px/frame)
    _build_scroll_table!(list, atlas, 500, 0f0)
    execute_cached!(fb_c, list, atlas, cache)
    execute!(fb_r, list, atlas)
    t_full = Float64[]; t_scroll = Float64[]
    max_alloc = 0; mismatches = 0
    for f in 1:60
        sy = Float32(f * 36)
        _build_scroll_table!(list, atlas, 500, sy)
        t0 = time_ns()
        b = @allocated execute_cached!(fb_c, list, atlas, cache)
        t1 = time_ns()
        push!(t_scroll, (t1 - t0) * 1e-6)
        max_alloc = max(max_alloc, b)

        t2 = time_ns()
        clear!(fb_r, rgba(0, 0, 0)); execute!(fb_r, list, atlas)
        t3 = time_ns()
        push!(t_full, (t3 - t2) * 1e-6)
        fb_c.pixels != fb_r.pixels && (mismatches += 1)
    end
    sort!(t_full); sort!(t_scroll)
    println("1. Scroll (36px/frame): full_p95=$(round(_pct(t_full, 0.95); digits=2)) ms | cached_p50=$(round(_pct(t_scroll, 0.50); digits=2)) ms | cached_p95=$(round(_pct(t_scroll, 0.95); digits=2)) ms | alloc=$(max_alloc) B | mismatch=$(mismatches)")

    # 2. Drawer open / slide (30 frames)
    tbl_layer = RetainedLayer(W, H)
    drw_layer = RetainedLayer(420, H)
    main_cache = LayerCache(W, H)
    drw_list = DrawList(512)
    main_list = DrawList(32)
    _build_scroll_table!(list, atlas, 500, 0f0)
    _build_drawer!(drw_list, atlas, 0)
    render_layer!(tbl_layer, list, atlas)
    render_layer!(drw_layer, drw_list, atlas)
    reset!(main_list)
    draw!(main_list, Rect(0f0, 0f0, Float32(W), Float32(H)), layer_texture(tbl_layer))
    draw!(main_list, Rect(Float32(W), 0f0, 420f0, Float32(H)), layer_texture(drw_layer))
    execute_cached!(fb_c, main_list, atlas, main_cache)

    fb_ref_tbl = Framebuffer(W, H)
    fb_ref_drw = Framebuffer(420, H)
    tex_ref_tbl = Texture2D(W, H)
    tex_ref_drw = Texture2D(420, H)
    ref_main_list = DrawList(32)

    t_drw = Float64[]; max_alloc_d = 0; mismatches_d = 0
    for f in 1:30
        dx = Float32(W - f * 14)
        _build_scroll_table!(list, atlas, 500, 0f0)
        _build_drawer!(drw_list, atlas, 0)
        t0 = time_ns()
        b1 = @allocated render_layer!(tbl_layer, list, atlas)
        b2 = @allocated render_layer!(drw_layer, drw_list, atlas)
        reset!(main_list)
        draw!(main_list, Rect(0f0, 0f0, Float32(W), Float32(H)), layer_texture(tbl_layer))
        draw!(main_list, Rect(dx, 0f0, 420f0, Float32(H)), layer_texture(drw_layer))
        b3 = @allocated execute_cached!(fb_c, main_list, atlas, main_cache)
        t1 = time_ns()
        push!(t_drw, (t1 - t0) * 1e-6)
        max_alloc_d = max(max_alloc_d, b1 + b2 + b3)

        execute!(fb_ref_tbl, list, atlas)
        copyto!(tex_ref_tbl.pixels, fb_ref_tbl.pixels); texture_mark_dirty!(tex_ref_tbl)
        execute!(fb_ref_drw, drw_list, atlas)
        copyto!(tex_ref_drw.pixels, fb_ref_drw.pixels); texture_mark_dirty!(tex_ref_drw)
        reset!(ref_main_list)
        draw!(ref_main_list, Rect(0f0, 0f0, Float32(W), Float32(H)), tex_ref_tbl)
        draw!(ref_main_list, Rect(dx, 0f0, 420f0, Float32(H)), tex_ref_drw)
        execute!(fb_r, ref_main_list, atlas)
        fb_c.pixels != fb_r.pixels && (mismatches_d += 1)
    end
    sort!(t_drw)
    println("2. Drawer slide (420x720): cached_p50=$(round(_pct(t_drw, 0.50); digits=2)) ms | cached_p95=$(round(_pct(t_drw, 0.95); digits=2)) ms | max=$(round(t_drw[end]; digits=2)) ms | alloc=$(max_alloc_d) B | mismatch=$(mismatches_d)")

    # 3. Search re-filter (30 frames)
    reset!(cache)
    _build_scroll_table!(list, atlas, 500, 0f0)
    execute_cached!(fb_c, list, atlas, cache)
    counts = (500, 200, 40, 8, 0, 500)
    t_ref = Float64[]; max_alloc_r = 0; mismatches_r = 0
    for f in 1:30
        nr = counts[mod1(f, length(counts))]
        _build_scroll_table!(list, atlas, nr, 0f0)
        t0 = time_ns()
        b = @allocated execute_cached!(fb_c, list, atlas, cache)
        t1 = time_ns()
        push!(t_ref, (t1 - t0) * 1e-6)
        max_alloc_r = max(max_alloc_r, b)
        execute!(fb_r, list, atlas)
        fb_c.pixels != fb_r.pixels && (mismatches_r += 1)
    end
    sort!(t_ref)
    println("3. Search re-filter: cached_p50=$(round(_pct(t_ref, 0.50); digits=2)) ms | cached_p95=$(round(_pct(t_ref, 0.95); digits=2)) ms | alloc=$(max_alloc_r) B | mismatch=$(mismatches_r)")

    # 4. Shadow/Glow focus toggle (500x400 card, 30 frames)
    function build_focus!(dl::DrawList, on::Bool)
        reset!(dl)
        draw!(dl, Rect(0f0, 0f0, Float32(W), Float32(H)), Fill(rgba(12, 18, 32)))
        if on
            draw!(dl, GlowRect(390f0, 160f0, 500f0, 400f0, 10f0, 12f0, 2f0, true), Fill(rgba(80, 180, 255, 160)))
        end
        draw!(dl, RoundedRect(390f0, 160f0, 500f0, 400f0, 10f0), Fill(rgba(28, 38, 58, 220)))
    end
    reset!(cache)
    build_focus!(list, false); execute_cached!(fb_c, list, atlas, cache)
    t_sh = Float64[]; max_alloc_s = 0; mismatches_s = 0
    for f in 1:30
        build_focus!(list, isodd(f))
        t0 = time_ns()
        b = @allocated execute_cached!(fb_c, list, atlas, cache)
        t1 = time_ns()
        push!(t_sh, (t1 - t0) * 1e-6)
        max_alloc_s = max(max_alloc_s, b)
        execute!(fb_r, list, atlas)
        fb_c.pixels != fb_r.pixels && (mismatches_s += 1)
    end
    sort!(t_sh)
    println("4. Shadow/Glow toggle (500x400): cached_p50=$(round(_pct(t_sh, 0.50); digits=2)) ms | cached_p95=$(round(_pct(t_sh, 0.95); digits=2)) ms | alloc=$(max_alloc_s) B | mismatch=$(mismatches_s)")
end

run_benchmarks()
