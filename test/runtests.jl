using Test
using Strata
using Strata.Dev
using Strata.Shm
# Names kept on the module but removed from `export`. Tests call them unqualified.
using Strata: Glyph, draw_text!, draw_int!, draw_fixed2!, sdl_key_down, NodeKind,
    SDL_WINDOWEVENT_DISPLAY_CHANGED,
    platform_build_file_dialog_cmd, platform_parse_ipv4_be, platform_pack_sockaddr_in!,
    state_find_slot, state_update_rect!, state_update_split!,
    NODE_HSTACK, NODE_ZSTACK, NODE_LABEL, NODE_BUTTON, NODE_TEXT_INPUT, NODE_RECT,
    NODE_MODAL, NODE_FREE_CANVAS, NODE_FREE_ITEM, NODE_GLASS_PANEL

function is_builtin_or_intrinsic(callee)
    callee isa Core.Builtin && return true
    callee isa Core.IntrinsicFunction && return true
    if callee isa GlobalRef && isdefined(callee.mod, callee.name)
        val = getfield(callee.mod, callee.name)
        return val isa Core.Builtin || val isa Core.IntrinsicFunction
    end
    return false
end

function assert_zero_dynamic_dispatch(f, argtypes)
    cts = code_typed(f, argtypes; optimize = true)
    @test length(cts) == 1
    ir, rettype = cts[1]
    @test isconcretetype(rettype) || rettype === Nothing
    dynamic_calls = Any[]
    for stmt in ir.code
        if stmt isa Expr && stmt.head === :call
            callee = stmt.args[1]
            if !is_builtin_or_intrinsic(callee)
                push!(dynamic_calls, stmt)
            end
        end
    end
    if !isempty(dynamic_calls)
        @warn "Dynamic calls found in $f$argtypes" dynamic_calls
    end
    @test isempty(dynamic_calls)
end

# --- BEGIN STRATA_TEST_SHARD HELPERS ---
const _RUNTEST_FILES_PART1 = String[
    "test_layout_engine.jl",
    "test_input_focus.jl",
    "scroll_split_tests.jl",
    "overlay_widgets_tests.jl",
    "test_snapshot.jl",
    "test_plots.jl",
    "test_plots_v3.jl",
    "test_modal_textarea.jl",
    "test_app_shell.jl",
    "test_themes_mono.jl",
    "test_typography.jl",
    "test_canvas.jl",
    "test_controls.jl",
    "test_chrome_settings.jl",
    "test_ui_polish.jl",
    "test_m11_cursors_disabled.jl",
    "test_m11_anim_shadow.jl",
    "test_m11_theme_custom.jl",
    "test_m11_widgets.jl",
    "test_m11_plot_v4_knob.jl",
    "test_m11_ergonomics.jl",
    "test_m12_text_editing.jl",
    "test_m12_click_backspace.jl",
    "test_png_decode.jl",
    "test_png_limits.jl",
    "test_png_checksum.jl",
    "test_m12_assets_markdown.jl",
    "test_m12_table_v2.jl",
    "test_m12_shm_v2.jl",
    "test_m13_unicode_atlas.jl",
    "test_m13_hidpi.jl",
    "test_m12_dnd_window.jl",
    "test_m12_qt_widgets.jl",
    "test_desktop_ui.jl",
    "test_code_editor.jl",
    "test_platform_dialogs.jl",
    "test_docking.jl",
    "test_multi_window.jl",
    "test_shm_bridge.jl",
    "test_shm_example.jl",
    "test_mutate_and_shm_shards.jl",
    "test_dev_mode.jl",
    "test_dev_protocol.jl",
    "test_designer.jl",
    "test_sgui_codegen.jl",
    "test_dev_live_e2e.jl",
    "test_io_poll.jl",
    "test_table.jl",
    "test_menus_plotv2.jl",
    "test_textures.jl",
    "test_heatmap.jl",
    "test_png_cache.jl",
    "test_temp_cleanup.jl",
    "test_run_ps1_julia_bin_path.jl",
    "test_windows_apps.jl",
    "test_o10_windows_gauntlet.jl",
    "test_o4_cache_scripts.jl",
    "test_showcase_example.jl",
    "test_regular_file.jl",
]

const _RUNTEST_FILES_PART2 = String[
    "test_sprites_audio.jl",
    "test_live_edit.jl",
    "test_glass.jl",
    "test_gpu_export.jl",
    "test_layer_cache.jl",
    "test_gallery.jl",
    "test_element_viewer_beam.jl",
    "test_api_freeze.jl",
]

# Rounded Linux timings with extra allowance for Windows PowerShell fixtures.
const _RUNTEST_WEIGHTS = Dict{String, Float64}(
    "test_live_edit.jl" => 145.0,
    "test_typography.jl" => 77.0,
    "test_o10_windows_gauntlet.jl" => 70.0,
    "test_o4_cache_scripts.jl" => 58.0,
    "test_mutate_and_shm_shards.jl" => 52.0,
    "test_m12_table_v2.jl" => 49.0,
    "test_m12_shm_v2.jl" => 48.0,
    "test_temp_cleanup.jl" => 43.0,
    "test_m12_dnd_window.jl" => 36.0,
    "test_m12_qt_widgets.jl" => 27.0,
    "test_shm_bridge.jl" => 27.0,
    "test_gallery.jl" => 23.0,
    "test_m11_ergonomics.jl" => 21.0,
    "test_code_editor.jl" => 16.0,
    "test_shm_example.jl" => 16.0,
    "test_app_shell.jl" => 15.0,
    "test_m11_widgets.jl" => 15.0,
    "test_glass.jl" => 15.0,
    "test_png_decode.jl" => 14.0,
    "test_windows_apps.jl" => 12.0,
    "test_menus_plotv2.jl" => 11.0,
    "test_layer_cache.jl" => 11.0,
    "test_input_focus.jl" => 9.0,
    "test_io_poll.jl" => 9.0,
    "test_m13_hidpi.jl" => 8.0,
    "test_showcase_example.jl" => 8.0,
    "test_element_viewer_beam.jl" => 8.0,
    "test_m11_theme_custom.jl" => 7.0,
    "test_regular_file.jl" => 7.0,
    "test_png_limits.jl" => 6.0,
    "test_gpu_export.jl" => 6.0,
    "test_layout_engine.jl" => 5.0,
    "test_ui_polish.jl" => 5.0,
    "test_m13_unicode_atlas.jl" => 5.0,
    "test_desktop_ui.jl" => 5.0,
    "test_platform_dialogs.jl" => 5.0,
    "test_sprites_audio.jl" => 5.0,
)

function _parse_test_shard(spec::AbstractString)::Tuple{Int, Int}
    s = strip(String(spec))
    isempty(s) && return (0, 1)
    m = match(r"^([1-9]\d*)/([1-9]\d*)$", s)
    m === nothing && error("Invalid STRATA_TEST_SHARD=$(repr(spec)): expected \"k/N\" with 1 <= k <= N")
    k = parse(Int, m.captures[1])
    n = parse(Int, m.captures[2])
    (1 <= k <= n) || error("Invalid STRATA_TEST_SHARD=$(repr(spec)): expected \"k/N\" with 1 <= k <= N")
    return (k, n)
end

function _assign_test_shards(
    files::AbstractVector{<:AbstractString},
    n_shards::Int;
    weights::AbstractDict{String, Float64} = _RUNTEST_WEIGHTS,
    shard1_base_weight::Float64 = 35.0,
)::Dict{String, Int}
    n_shards >= 1 || error("n_shards must be >= 1, got $n_shards")
    order = sort(collect(eachindex(files)); by = i -> (-get(weights, String(files[i]), 1.0), i))
    loads = fill(0.0, n_shards)
    loads[1] = shard1_base_weight
    assignment = Dict{String, Int}()
    sizehint!(assignment, length(files))
    for i in order
        f = String(files[i])
        s = argmin(loads)
        assignment[f] = s
        loads[s] += get(weights, f, 1.0)
    end
    return assignment
end

_should_run_inline(shard_idx::Int)::Bool = (shard_idx == 0 || shard_idx == 1)
_should_run_file(file::AbstractString, shard_idx::Int, shard_map::Dict{String, Int})::Bool =
    (shard_idx == 0 || shard_map[String(file)] == shard_idx)

function _timed_include(include_fn, file)
    # The sharding tests also exercise this helper with a mock include function.
    (include_fn === Main.include && get(ENV, "STRATA_TEST_TIMINGS", "") == "1") ||
        return include_fn(file)
    started = time_ns()
    try
        return include_fn(file)
    finally
        println("STRATA_TEST_TIME file=", file, " seconds=", (time_ns() - started) / 1e9)
    end
end

function _run_sharded_includes!(
    include_fn::Function,
    files::AbstractVector{<:AbstractString},
    shard_idx::Int,
    shard_map::Dict{String, Int},
    included::Vector{String},
)::Int
    n = 0
    for f in files
        if _should_run_file(f, shard_idx, shard_map)
            _timed_include(include_fn, f)
            push!(included, String(f))
            n += 1
        end
    end
    return n
end
# --- END STRATA_TEST_SHARD HELPERS ---

@testset "Strata Core, Layout, SDF Font, Tiled CPU & GPU Tessellation Proofs" begin
    _worker_mode = get(ENV, "STRATA_TEST_WORKER_MODE", "") == "1"
    _worker_inline = !_worker_mode || get(ENV, "STRATA_TEST_WORKER_INLINE", "1") == "1"
    _worker_ci_sharding = !_worker_mode || get(ENV, "STRATA_TEST_WORKER_CI_SHARDING", "1") == "1"
    _outer_ts = Test.get_testset()

    shard_idx, n_shards = _parse_test_shard(get(ENV, "STRATA_TEST_SHARD", ""))
    shard_map = shard_idx == 0 ? Dict{String, Int}() : _assign_test_shards(vcat(_RUNTEST_FILES_PART1, _RUNTEST_FILES_PART2), n_shards)
    _included_files = String[]

    try
    if (_worker_mode ? _worker_inline : _should_run_inline(shard_idx))
    @testset "All primitives, metrics, vertices & commands are isbits" begin
        @test isbitstype(Vec2)
        @test isbitstype(ColorRGBA)
        @test isbitstype(ClipRect)
        @test isbitstype(Fill)
        @test isbitstype(Stroke)
        @test isbitstype(Rect)
        @test isbitstype(RoundedRect)
        @test isbitstype(Circle)
        @test isbitstype(Line)
        @test isbitstype(Triangle)
        @test isbitstype(Glyph)
        @test isbitstype(SDFGlyph)
        @test isbitstype(DrawCommand)
        @test isbitstype(GlyphMetric)
        @test isbitstype(Vertex)
        @test isbitstype(BatchCmd)
        @test isbitstype(Edges)
        @test sizeof(Vertex) == 24
    end

    @testset "Primitives rasterize & clip properly" begin
        fb = Framebuffer(128, 128)
        list = DrawList(128)
        clear!(fb, rgba(0, 0, 0))

        draw!(list, Rect(10.0f0, 10.0f0, 20.0f0, 20.0f0), Fill(rgba(255, 0, 0)))
        draw!(list, RoundedRect(40.0f0, 10.0f0, 30.0f0, 30.0f0, 8.0f0), Fill(rgba(0, 255, 0)))
        draw!(list, Circle(90.0f0, 25.0f0, 12.0f0), Fill(rgba(0, 0, 255)))
        draw!(list, Line(Vec2(10.0f0, 60.0f0), Vec2(100.0f0, 60.0f0)), Stroke(rgba(255, 255, 0), 4.0f0))
        draw!(list, Triangle(Vec2(20.0f0, 80.0f0), Vec2(60.0f0, 80.0f0), Vec2(40.0f0, 115.0f0)), Fill(rgba(255, 0, 255)))
        draw_text!(list, 70.0f0, 90.0f0, "HI", 2.0f0, rgba(255, 255, 255))

        set_clip!(list, 0.0f0, 0.0f0, 10.0f0, 10.0f0)
        draw!(list, Rect(110.0f0, 110.0f0, 10.0f0, 10.0f0), Fill(rgba(255, 255, 255)))
        reset_clip!(list)

        execute!(fb, list)

        px(x, y) = fb.pixels[y * Int(fb.width) + x + 1]
        @test px(15, 15) == rgba(255, 0, 0).argb
        @test px(55, 25) == rgba(0, 255, 0).argb
        @test px(90, 25) == rgba(0, 0, 255).argb
        @test px(50, 60) == rgba(255, 255, 0).argb
        @test px(40, 95) == rgba(255, 0, 255).argb
        @test px(115, 115) == rgba(0, 0, 0).argb
    end

    @testset "Multiple-dispatch hit testing" begin
        # Rect: interior, all 4 exact edges & corners, and outside each side
        rect = Rect(10.0f0, 10.0f0, 50.0f0, 50.0f0)
        @test hit_test(rect, Vec2(25.0f0, 25.0f0))
        @test hit_test(rect, Vec2(10.0f0, 25.0f0))
        @test hit_test(rect, Vec2(60.0f0, 25.0f0))
        @test hit_test(rect, Vec2(25.0f0, 10.0f0))
        @test hit_test(rect, Vec2(25.0f0, 60.0f0))
        @test hit_test(rect, Vec2(10.0f0, 10.0f0))
        @test hit_test(rect, Vec2(60.0f0, 60.0f0))
        @test !hit_test(rect, Vec2(9.9f0, 25.0f0))
        @test !hit_test(rect, Vec2(60.1f0, 25.0f0))
        @test !hit_test(rect, Vec2(25.0f0, 9.9f0))
        @test !hit_test(rect, Vec2(25.0f0, 60.1f0))

        # Circle: interior, exact Pythagorean boundary (12^2 + 16^2 == 20^2), outside X/Y/diag
        circ = Circle(50.0f0, 50.0f0, 20.0f0)
        @test hit_test(circ, Vec2(60.0f0, 50.0f0))
        @test hit_test(circ, Vec2(62.0f0, 66.0f0))
        @test !hit_test(circ, Vec2(75.0f0, 50.0f0))
        @test !hit_test(circ, Vec2(50.0f0, 75.0f0))
        @test !hit_test(circ, Vec2(63.0f0, 66.0f0))

        # RoundedRect: non-origin (cx=40, cy=40, inner corner center (60, 50), rad=10)
        rr = RoundedRect(10.0f0, 20.0f0, 60.0f0, 40.0f0, 10.0f0)
        @test hit_test(rr, Vec2(40.0f0, 40.0f0))
        @test hit_test(rr, Vec2(12.0f0, 40.0f0))
        @test hit_test(rr, Vec2(40.0f0, 22.0f0))
        @test hit_test(rr, Vec2(10.0f0, 40.0f0))
        @test hit_test(rr, Vec2(70.0f0, 40.0f0))
        @test hit_test(rr, Vec2(40.0f0, 20.0f0))
        @test hit_test(rr, Vec2(40.0f0, 60.0f0))
        @test hit_test(rr, Vec2(66.0f0, 58.0f0))   # exact corner arc: 6^2 + 8^2 == 10^2
        @test !hit_test(rr, Vec2(67.0f0, 58.0f0))  # just outside corner arc
        @test !hit_test(rr, Vec2(11.0f0, 21.0f0))  # corner cutout inside bbox
        @test !hit_test(rr, Vec2(9.0f0, 40.0f0))
        @test !hit_test(rr, Vec2(71.0f0, 40.0f0))
        @test !hit_test(rr, Vec2(40.0f0, 19.0f0))
        @test !hit_test(rr, Vec2(40.0f0, 61.0f0))

        # Triangle: non-origin, non-zero coords, all 3 edges, outside all 3 edges, & reversed winding
        p0 = Vec2(10.0f0, 20.0f0)
        p1 = Vec2(30.0f0, 24.0f0)
        p2 = Vec2(16.0f0, 44.0f0)
        tri = Triangle(p0, p1, p2)
        @test hit_test(tri, Vec2(18.0f0, 28.0f0))
        @test hit_test(tri, Vec2(20.0f0, 22.0f0))  # midpoint p0-p1
        @test hit_test(tri, Vec2(23.0f0, 34.0f0))  # midpoint p1-p2
        @test hit_test(tri, Vec2(13.0f0, 32.0f0))  # midpoint p2-p0
        @test !hit_test(tri, Vec2(20.0f0, 18.0f0)) # outside p0-p1
        @test !hit_test(tri, Vec2(28.0f0, 36.0f0)) # outside p1-p2
        @test !hit_test(tri, Vec2(10.0f0, 32.0f0)) # outside p2-p0

        tri_rev = Triangle(p0, p2, p1)
        @test hit_test(tri_rev, Vec2(18.0f0, 28.0f0))
        @test !hit_test(tri_rev, Vec2(20.0f0, 18.0f0))
    end

    @testset "FreeType TrueType SDF Font Atlas & CPU SDF Rendering" begin
        fpath = default_system_font_path()
        atlas = load_sdf_font(fpath; base_px = 40, atlas_size = 1024)
        @test atlas.loaded
        @test measure_text_width(atlas, "Hello", 24.0f0) > 20.0f0
        @test (@allocated measure_text_width(atlas, "Hello", 24.0f0)) == 0

        fb = Framebuffer(256, 80)
        list = DrawList(128)
        clear!(fb, rgba(0, 0, 0))
        draw_sdf_text!(list, atlas, 10.0f0, 16.0f0, "Strata", 32.0f0, rgba(255, 255, 255))
        execute!(fb, list, atlas)
        # Verify non-black SDF glyph pixels were rasterized
        lit = count(p -> (p & 0x00ffffff) != 0x00000000, fb.pixels)
        @test lit > 200
    end
    end # _should_run_inline(shard_idx)

    _w_files = String[]
    if _worker_mode
        _w_files = String[String(strip(s)) for s in split(get(ENV, "STRATA_TEST_WORKER_FILES", ""), ',') if !isempty(strip(s))]
        for _wf in _w_files
            _timed_include(include, _wf)
            push!(_included_files, _wf)
        end
    else
        _run_sharded_includes!(include, _RUNTEST_FILES_PART1, shard_idx, shard_map, _included_files)
    end

    if (_worker_mode ? _worker_inline : _should_run_inline(shard_idx))
    @testset "Interactive demo helpers stay unexported" begin
        for name in (:DemoState, :init_particles, :step_demo!, :build_demo_list!,
                     :render_demo!, :render_demo_tiled!, :record_frame_time!)
            @test !Base.isexported(Strata, name)
            @test isdefined(Strata, name)
        end
        st = Strata.DemoState(32, 32; scene = 1, stress_count = 4)
        @test st.stress_count == Int32(4)
    end

    @testset "Tiled Software Rasterizer exact pixel parity & 0 allocations" begin
        atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        fb_seq = Framebuffer(640, 360)
        fb_tiled = Framebuffer(640, 360)
        list = DrawList(8192)
        input = InputState()
        ctx = UIContext(atlas, input)
        work = TileWork(fb_tiled; ntiles = 8)
        st = Strata.DemoState(640, 360; scene = 1, stress_count = 400)

        for sc in (Int32(1), Int32(2), Int32(4))
            st.scene = sc
            Strata.render_demo!(fb_seq, list, st, input, ctx)
            Strata.render_demo_tiled!(fb_tiled, list, st, input, ctx, work)
            @test fb_seq.pixels == fb_tiled.pixels
        end

        # Verify 0 allocations in single-threaded tile path
        st.scene = Int32(4)
        Strata.render_demo_tiled!(fb_tiled, list, st, input, ctx, work)
        if Threads.nthreads() == 1
            @test (@allocated Strata.render_demo_tiled!(fb_tiled, list, st, input, ctx, work)) == 0
        end
    end

    @testset "OpenGL MeshBuffer Tessellation (all primitives, scissor batches, 0 alloc)" begin
        atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        list = DrawList(4096)
        input = InputState()
        ctx = UIContext(atlas, input)
        mesh = MeshBuffer(32768, 98304, 64)
        st = Strata.DemoState(640, 360; scene = 1, stress_count = 500)

        for sc in (Int32(1), Int32(2), Int32(4))
            st.scene = sc
            Strata.build_demo_list!(list, st, input, ctx, 640.0f0, 360.0f0)
            tessellate!(mesh, list, atlas, Int32(640), Int32(360))
            @test mesh.vcount > 0
            @test mesh.icount > 0
            @test mesh.bcount >= 1
            @test (@allocated tessellate!(mesh, list, atlas, Int32(640), Int32(360))) == 0
            for s in (1.0f0, 1.25f0, 1.5f0)
                tessellate!(mesh, list, atlas, Int32(640), Int32(360), s, s)
                @test mesh.vcount > 0
                @test (@allocated tessellate!(mesh, list, atlas, Int32(640), Int32(360), s, s)) == 0
            end
        end

        # Scene 1 uses scissor clipping -> must split into >= 3 batches (pre-clip, clipped, post-clip)
        st.scene = Int32(1)
        Strata.build_demo_list!(list, st, input, ctx, 640.0f0, 360.0f0)
        tessellate!(mesh, list, atlas, Int32(640), Int32(360))
        @test mesh.bcount >= 3
        assert_zero_dynamic_dispatch(tessellate!, (MeshBuffer, DrawList, SDFFontAtlas, Int32, Int32))
        assert_zero_dynamic_dispatch(tessellate!, (MeshBuffer, DrawList, SDFFontAtlas, Int32, Int32, Float32, Float32))
    end

    @testset "Zero heap allocations in steady-state render loop (all 4 scenes)" begin
        atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        fb = Framebuffer(640, 360)
        list = DrawList(16384)
        input = InputState()
        ctx = UIContext(atlas, input)
        st = Strata.DemoState(640, 360; scene = 1, stress_count = 1000)

        for sc in (Int32(1), Int32(2), Int32(3), Int32(4))
            st.scene = sc
            Strata.step_demo!(st, input, 0.016f0, 640.0f0, 360.0f0)
            Strata.render_demo!(fb, list, st, input, ctx)

            @test (@allocated Strata.step_demo!(st, input, 0.016f0, 640.0f0, 360.0f0)) == 0
            @test (@allocated Strata.render_demo!(fb, list, st, input, ctx)) == 0
        end
    end

    @testset "Static dispatch & type stability audit (code_typed)" begin
        assert_zero_dynamic_dispatch(draw!, (DrawList, Rect, Fill))
        assert_zero_dynamic_dispatch(draw!, (DrawList, RoundedRect, Fill))
        assert_zero_dynamic_dispatch(draw!, (DrawList, RoundedRect, Stroke))
        assert_zero_dynamic_dispatch(draw!, (DrawList, Circle, Fill))
        assert_zero_dynamic_dispatch(draw!, (DrawList, Circle, Stroke))
        assert_zero_dynamic_dispatch(draw!, (DrawList, Line, Stroke))
        assert_zero_dynamic_dispatch(draw!, (DrawList, Triangle, Fill))
        assert_zero_dynamic_dispatch(draw!, (DrawList, Triangle, Stroke))
        assert_zero_dynamic_dispatch(draw!, (DrawList, SDFGlyph, Fill))
        assert_zero_dynamic_dispatch(draw!, (DrawList, DrawPanel, DrawPanelStyle))
        assert_zero_dynamic_dispatch(draw!, (DrawList, DrawButton, DrawButtonStyle))
        assert_zero_dynamic_dispatch(draw!, (DrawList, DrawProgressBar, DrawProgressBarStyle))
        assert_zero_dynamic_dispatch(draw!, (DrawList, DrawCrosshair, Stroke))
        assert_zero_dynamic_dispatch(execute!, (Framebuffer, DrawList, SDFFontAtlas))
        assert_zero_dynamic_dispatch(execute!, (GLBackend, DrawList, ColorRGBA))
        assert_zero_dynamic_dispatch(Strata.step_demo!, (Strata.DemoState, InputState, Float32, Float32, Float32))
        assert_zero_dynamic_dispatch(Strata.build_demo_list!, (DrawList, Strata.DemoState, InputState, UIContext, Float32, Float32))
        assert_zero_dynamic_dispatch(Strata.render_demo!, (Framebuffer, DrawList, Strata.DemoState, InputState, UIContext))
    end

    @testset "Clean Architecture Dependency Rule (inward-only boundaries)" begin
        function strip_comments_and_docstrings(src::String)::String
            out = IOBuffer()
            n = lastindex(src)
            i = firstindex(src)
            in_str = false
            in_doc = false
            in_line_comment = false
            block_comment_depth = 0

            while i <= n
                if in_doc
                    if i + 2 <= n && src[i] == '"' && src[nextind(src, i)] == '"' && src[nextind(src, i, 2)] == '"'
                        in_doc = false
                        write(out, ' ')
                        i = nextind(src, i, 3)
                        continue
                    end
                    write(out, src[i] == '\n' ? '\n' : ' ')
                    i = nextind(src, i)
                    continue
                elseif block_comment_depth > 0
                    if i < n && src[i] == '#' && src[nextind(src, i)] == '='
                        block_comment_depth += 1
                        write(out, ' ')
                        i = nextind(src, i, 2)
                        continue
                    elseif i < n && src[i] == '=' && src[nextind(src, i)] == '#'
                        block_comment_depth -= 1
                        write(out, ' ')
                        i = nextind(src, i, 2)
                        continue
                    end
                    write(out, src[i] == '\n' ? '\n' : ' ')
                    i = nextind(src, i)
                    continue
                elseif in_line_comment
                    if src[i] == '\n'
                        in_line_comment = false
                        write(out, '\n')
                    else
                        write(out, ' ')
                    end
                    i = nextind(src, i)
                    continue
                elseif in_str
                    c = src[i]
                    write(out, c)
                    if c == '\\' && i < n
                        ni = nextind(src, i)
                        write(out, src[ni])
                        i = nextind(src, ni)
                        continue
                    elseif c == '"'
                        in_str = false
                    end
                    i = nextind(src, i)
                    continue
                end

                # Normal code mode
                c = src[i]
                if i + 2 <= n && c == '"' && src[nextind(src, i)] == '"' && src[nextind(src, i, 2)] == '"'
                    in_doc = true
                    write(out, ' ')
                    i = nextind(src, i, 3)
                elseif i < n && c == '#' && src[nextind(src, i)] == '='
                    block_comment_depth = 1
                    write(out, ' ')
                    i = nextind(src, i, 2)
                elseif c == '#'
                    in_line_comment = true
                    write(out, ' ')
                    i = nextind(src, i)
                elseif c == '"'
                    in_str = true
                    write(out, c)
                    i = nextind(src, i)
                else
                    write(out, c)
                    i = nextind(src, i)
                end
            end
            return String(take!(out))
        end

        # Verify boundary scanner catches real references and ignores comments/docstrings
        @test occursin(r"\bSDL_", strip_comments_and_docstrings("ccall(:SDL_Init, Cvoid, ())"))
        @test occursin(r"\bFramebuffer\b", strip_comments_and_docstrings("f(fb::Framebuffer) = fb"))
        @test !occursin(r"\bSDL_", strip_comments_and_docstrings("# SDL_Init\n\"\"\"Framebuffer\"\"\"\nx = 1"))
        @test !occursin(r"\bFramebuffer\b", strip_comments_and_docstrings("\"\"\"Does not touch Framebuffer.\"\"\"\n#= SDL_Init =#\nx = 1"))

        src_dir = normpath(joinpath(@__DIR__, "..", "src"))
        core_files = ("types.jl", "snapshot.jl", "font.jl", "drawlist.jl", "font_atlas.jl", "widgets.jl", "ui_state.jl", "ui_overlays.jl", "ui_plots.jl", "ui_heatmap.jl", "ui_icons.jl", "ui_dock.jl", "dev_state.jl", "layout_engine.jl", "ui_containers.jl", "ui_accessibility.jl", "ui_glass.jl", "ui_widgets.jl", "ui_table.jl", "ui_controls.jl", "ui_chrome.jl", "ui_desktop.jl", "ui_code_editor.jl", "ui_file_dialog.jl", "ui_dev.jl", "ui_designer.jl", "sgui_format.jl", "sgui_codegen.jl", "dev_protocol.jl", "shm_protocol.jl", "live_edit.jl")
        core_forbidden = (
            ("SDL2_jll", r"\bSDL2_jll\b"),
            ("libsdl2", r"\blibsdl2\b"),
            ("_sdl_ccall", r"\b_sdl_ccall\b"),
            ("LIBSDL2", r"\bLIBSDL2\b"),
            ("SDLWindow", r"\bSDLWindow\b"),
            ("SDL_", r"\bSDL_"),
            ("FreeType2_jll", r"\bFreeType2_jll\b"),
            ("libfreetype", r"\blibfreetype\b"),
            ("_ft_ccall", r"\b_ft_ccall\b"),
            ("LIBFREETYPE", r"\bLIBFREETYPE\b"),
            ("FT_", r"\bFT_"),
            ("GLBackend", r"\bGLBackend\b"),
            ("GLProcs", r"\bGLProcs\b"),
            ("Framebuffer", r"\bFramebuffer\b"),
            ("ccall(", r"\bccall\s*\("),
            ("@ccall", r"@ccall\b"),
            ("open(", r"\bopen\s*\("),
            ("println(", r"\bprintln\s*\("),
        )
        for fname in core_files
            code = strip_comments_and_docstrings(read(joinpath(src_dir, fname), String))
            for (label, pat) in core_forbidden
                @test !occursin(pat, code) || error("Dependency Rule violation in core $fname: matched $label")
            end
        end

        raster_files = ("rasterizer.jl", "tiled_rasterizer.jl", "layer_cache.jl", "gpu_shaders.jl", "gpu_export.jl", "png_export.jl", "png_decode.jl")
        raster_forbidden = (
            ("SDL2_jll", r"\bSDL2_jll\b"),
            ("libsdl2", r"\blibsdl2\b"),
            ("_sdl_ccall", r"\b_sdl_ccall\b"),
            ("LIBSDL2", r"\bLIBSDL2\b"),
            ("SDLWindow", r"\bSDLWindow\b"),
            ("SDL_", r"\bSDL_"),
            ("FreeType2_jll", r"\bFreeType2_jll\b"),
            ("libfreetype", r"\blibfreetype\b"),
            ("_ft_ccall", r"\b_ft_ccall\b"),
            ("LIBFREETYPE", r"\bLIBFREETYPE\b"),
            ("GLBackend", r"\bGLBackend\b"),
            ("GLProcs", r"\bGLProcs\b"),
        )
        for fname in raster_files
            code = strip_comments_and_docstrings(read(joinpath(src_dir, fname), String))
            for (label, pat) in raster_forbidden
                @test !occursin(pat, code) || error("Dependency Rule violation in adapter $fname: matched $label")
            end
        end

        for fname in ("ttf_atlas.jl", "gl_backend.jl")
            code = strip_comments_and_docstrings(read(joinpath(src_dir, fname), String))
            @test !occursin(r"\bFramebuffer\b", code) || error("Dependency Rule violation in adapter $fname: matched Framebuffer")
        end

        for fname in ("gpu_shaders.jl", "gpu_export.jl")
            code = strip_comments_and_docstrings(read(joinpath(src_dir, fname), String))
            for (label, pat) in (("Framebuffer", r"\bFramebuffer\b"), ("ccall(", r"\bccall\s*\("), ("@ccall", r"@ccall\b"))
                @test !occursin(pat, code) || error("Dependency Rule violation in adapter $fname: matched $label")
            end
        end
    end

    @testset "Milestone Spec & Slice Plan Gate" begin
        specs_dir = joinpath(@__DIR__, "..", "docs", "specs")
        spec_files = sort(readdir(specs_dir))
        checked = 0
        for fname in spec_files
            m = match(r"^milestone-(\d+)-(.+)\.md$", fname)
            m === nothing && continue
            m.captures[2] == "slices" && continue
            checked += 1
            slice_name = "milestone-$(m.captures[1])-slices.md"
            slice_path = joinpath(specs_dir, slice_name)
            @test isfile(slice_path) || error("Missing required slice plan $slice_name for $fname")
            sc = read(slice_path, String)
            for req in ("flowchart", "Vertical Goal", "Pre-Agreed Public Seam", "Depends On", "File Ownership", "Verification Oracle")
                @test occursin(req, sc) || error("$slice_name missing required slice-plan section/field: $req")
            end
        end
        @test checked >= 5
    end
    end # _should_run_inline(shard_idx)

    # finish() throws on the outer @testset line when anything failed, so an
    # include after `end` never runs. Keep later suites inside the testset.
    if !_worker_mode
        _run_sharded_includes!(include, _RUNTEST_FILES_PART2, shard_idx, shard_map, _included_files)

        @testset "Runtime shard include count guard" begin
            _all_sharded = vcat(_RUNTEST_FILES_PART1, _RUNTEST_FILES_PART2)
            _expected_bucket = shard_idx == 0 ? _all_sharded : String[f for f in _all_sharded if shard_map[f] == shard_idx]
            @test length(_included_files) >= 1
            @test length(_included_files) == length(_expected_bucket)
            @test _included_files == _expected_bucket
        end
    else
        @testset "Runtime worker include count guard" begin
            @test !isempty(_w_files)
            @test length(_included_files) >= 1
            @test length(_included_files) == length(_w_files)
            @test _included_files == _w_files
        end
    end

    # Run CI sharding, LCOV merge, and O9 runner verification unconditionally once
    # on every shard (kept outside _RUNTEST_FILES_PART1/2 so the include guard is non-circular).
    if _worker_ci_sharding
        include("test_ci_sharding.jl")
        include("test_o9_jobs.jl")
    end
    finally
        if _worker_mode
            _tc = Test.get_test_counts(_outer_ts)
            println("STRATA_WORKER_SUMMARY pass=$(_tc.passes + _tc.cumulative_passes) fail=$(_tc.fails + _tc.cumulative_fails) error=$(_tc.errors + _tc.cumulative_errors) broken=$(_tc.broken + _tc.cumulative_broken) files=$(length(_included_files))")
            flush(stdout)
        end
    end
end
