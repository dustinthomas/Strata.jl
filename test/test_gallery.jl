using Test
using TOML
using Strata

module _TestElementViewer
    using Strata
    include(joinpath(@__DIR__, "..", "examples", "element_viewer", "element_viewer_app.jl"))
end

module _TestGalleryPages
    include(joinpath(@__DIR__, "..", "docs", "gallery", "generate_pages.jl"))
end

module _TestGalleryRecorder
    using Strata
    include(joinpath(@__DIR__, "..", "docs", "gallery", "record.jl"))
end

@testset "Showcase Gallery & ElementViewer" begin
    @testset "ElementViewer physics, interaction & 0 B/frame" begin
        @test length(_TestElementViewer.ELEMENT_TABLE) == 36
        st = _TestElementViewer.ElementViewerState()

        # Room temperature (298.15 K): Br (35) is liquid, Fe (26) is solid, N (7) is gas
        @test st.phases[35] == _TestElementViewer.PHASE_LIQUID
        @test st.phases[26] == _TestElementViewer.PHASE_SOLID
        @test st.phases[7]  == _TestElementViewer.PHASE_GAS

        # 77.36 K: N2 is at its boiling point (kelvin >= boil_k -> Gas), Ar (18) is Solid
        _TestElementViewer.ev_set_temperature!(st, 77.36)
        @test st.phases[7]  == _TestElementViewer.PHASE_GAS
        @test st.phases[18] == _TestElementViewer.PHASE_SOLID

        # 1811 K: Iron melts -> Liquid, Carbon (6) -> Solid
        _TestElementViewer.ev_set_temperature!(st, 1811.0)
        @test st.phases[26] == _TestElementViewer.PHASE_LIQUID
        @test st.phases[6]  == _TestElementViewer.PHASE_SOLID

        # 25,000 K: Hydrogen -> Plasma
        _TestElementViewer.ev_set_temperature!(st, 25_000.0)
        @test st.phases[1] == _TestElementViewer.PHASE_PLASMA

        # Keyboard controls
        inp = InputState()
        ui = UIContext(empty_sdf_atlas(), inp)
        list = DrawList(8192)
        wf, hf = 960.0f0, 540.0f0

        _TestElementViewer.ev_set_temperature!(st, 500.0)
        inp.last_key = KEY_RIGHT
        _TestElementViewer.step_element_viewer!(st, inp, 0.016f0, wf, hf)
        @test st.temperature == 525.0

        inp.last_key = KEY_LEFT
        _TestElementViewer.step_element_viewer!(st, inp, 0.016f0, wf, hf)
        @test st.temperature == 500.0

        inp.last_key = KEY_SPACE
        _TestElementViewer.step_element_viewer!(st, inp, 0.016f0, wf, hf)
        @test st.paused == true
        inp.last_key = KEY_SPACE
        _TestElementViewer.step_element_viewer!(st, inp, 0.016f0, wf, hf)
        @test st.paused == false
        inp.last_key = Int32(0)

        # Mouse click on Iron tile (Z=26)
        tx, ty = _TestElementViewer.ev_tile_center(wf, hf, 26)
        inp.mouse_x = tx; inp.mouse_y = ty; inp.mouse_clicked = true
        _TestElementViewer.step_element_viewer!(st, inp, 0.016f0, wf, hf)
        inp.mouse_clicked = false
        @test st.selected == Int32(26)

        # Steady-state 0 B/frame check
        function _step_and_build!(l, s, u, w, h)
            _TestElementViewer.step_element_viewer!(s, u.input, 0.016f0, w, h)
            _TestElementViewer.build_element_viewer_frame!(l, s, u, w, h)
            return Int(l.count)
        end
        for _ in 1:3
            _step_and_build!(list, st, ui, wf, hf)
        end
        cnt = _step_and_build!(list, st, ui, wf, hf)
        @test cnt > 100
        allocs = @allocated _step_and_build!(list, st, ui, wf, hf)
        @test allocs == 0
    end

    @testset "Gallery manifest, AST resolution & recorder drift guard" begin
        root = normpath(joinpath(@__DIR__, ".."))
        n_scenes, errs = _TestGalleryPages.validate_gallery_manifest(root)
        @test n_scenes >= 5
        @test isempty(errs)

        manifest = TOML.parsefile(joinpath(root, "docs", "gallery.toml"))
        scenes = manifest["scenes"]
        @test scenes[1]["id"] == "element-viewer"
        @test get(scenes[1], "featured", false) == true

        for s in scenes
            src_path = joinpath(root, s["source"])
            vid_path = joinpath(root, s["video"])
            pos_path = joinpath(root, s["poster"])
            @test isfile(src_path)
            @test isfile(vid_path) && filesize(vid_path) > 4000
            @test filesize(vid_path) < 1_572_864 # < 1.5 MiB
            @test isfile(pos_path) && filesize(pos_path) > 500
            @test !haskey(s, "lines")
            blocks = _TestGalleryPages.resolve_function_blocks(src_path, String[String(f) for f in s["functions"]])
            @test !isempty(blocks)
        end
    end

    @testset "Zero-drift page generator (prettyurls, featured, escaping, multi-block)" begin
        root = normpath(joinpath(@__DIR__, ".."))
        manifest = TOML.parsefile(joinpath(root, "docs", "gallery.toml"))
        scenes = manifest["scenes"]

        for pretty in (false, true)
            mktempdir() do tmp_out
                nav = _TestGalleryPages.generate_gallery_pages!(;
                    repo_root = root,
                    out_dir = tmp_out,
                    prettyurls = pretty,
                )
                @test length(nav) == length(scenes)
                idx_md = read(joinpath(tmp_out, "index.md"), String)
                @test occursin("sg-gallery-hero", idx_md)
                @test occursin("sg-grid-2", idx_md)

                expected_prefix = pretty ? "../../" : "../"
                for s in scenes
                    id = s["id"]
                    @test occursin(id, idx_md)
                    md = read(joinpath(tmp_out, "$(id).md"), String)
                    @test occursin("<video autoplay loop muted playsinline", md)
                    @test occursin("poster=\"$(expected_prefix)assets/gallery/", md)
                    src_path = joinpath(root, s["source"])
                    all_lines = readlines(src_path)
                    blocks = _TestGalleryPages.resolve_function_blocks(src_path, String[String(f) for f in s["functions"]])
                    for blk in blocks
                        a, b = blk.start_line, blk.end_line
                        @test occursin("https://github.com/dustinthomas/Strata.jl/blob/master/$(s["source"])#L$(a)-L$(b)", md)
                        @test occursin(join(all_lines[a:b], "\n"), md)
                    end
                    if length(blocks) > 1
                        @test occursin("omitted)*", md)
                    end
                end
            end
        end

        # Synthetic negative/edge-case tests: missing fn, featured selection, HTML escaping, backtick fence
        mktempdir() do td
            src_jl = joinpath(td, "sample.jl")
            write(src_jl, """
            function first_fn(x)
                return x + 1
            end

            const UNRELATED_BETWEEN = 42

            function second_fn(x)
                # contains triple backticks: ```
                return x * 2
            end
            """)

            @test_throws ErrorException _TestGalleryPages.resolve_function_blocks(src_jl, ["missing_fn"])
            blks = _TestGalleryPages.resolve_function_blocks(src_jl, ["first_fn", "second_fn"])
            @test length(blks) == 2

            # Two featured entries must fail loudly
            man_dup = joinpath(td, "dup.toml")
            write(man_dup, """
            [[scenes]]
            id = "a"
            featured = true
            title = "A"
            description = "D"
            source = "sample.jl"
            functions = ["first_fn"]
            video = "v.mp4"
            poster = "p.webp"

            [[scenes]]
            id = "b"
            featured = true
            title = "B"
            description = "D"
            source = "sample.jl"
            functions = ["second_fn"]
            video = "v.mp4"
            poster = "p.webp"
            """)
            @test_throws ErrorException _TestGalleryPages.generate_gallery_pages!(
                repo_root = td, manifest_path = man_dup, out_dir = joinpath(td, "out_dup"),
            )

            # Featured = true on second entry + HTML escaping + 4-backtick fence
            man_esc = joinpath(td, "esc.toml")
            write(man_esc, """
            [[scenes]]
            id = "first-card"
            title = "First <Normal>"
            description = "Desc & 1"
            source = "sample.jl"
            functions = ["first_fn"]
            video = "v.mp4"
            poster = "p.webp"

            [[scenes]]
            id = "second-hero"
            featured = true
            title = "Hero \\"Quoted\\" & <Tag>"
            description = "Hero <desc> & \\"more\\""
            source = "sample.jl"
            functions = ["first_fn", "second_fn"]
            video = "v.mp4"
            poster = "p.webp"
            """)
            out_esc = joinpath(td, "out_esc")
            _TestGalleryPages.generate_gallery_pages!(repo_root = td, manifest_path = man_esc, out_dir = out_esc)
            idx_esc = read(joinpath(out_esc, "index.md"), String)
            @test occursin("Hero &quot;Quoted&quot; &amp; &lt;Tag&gt;", idx_esc)
            @test occursin("Hero &lt;desc&gt; &amp; &quot;more&quot;", idx_esc)
            # Hero section appears before .sg-grid-2 and contains second-hero
            hero_pos = findfirst("sg-gallery-hero", idx_esc)
            grid_pos = findfirst("sg-grid-2", idx_esc)
            @test hero_pos !== nothing && grid_pos !== nothing
            @test occursin("second-hero", idx_esc[first(hero_pos):first(grid_pos)])

            hero_md = read(joinpath(out_esc, "second-hero.md"), String)
            @test occursin("````julia", hero_md)
            @test occursin("omitted)*", hero_md)
        end
    end

    @testset "Scripted recorder Timeline, _tab_center & cursor overlay" begin
        tl = _TestGalleryRecorder.Timeline(; x = 100.0f0, y = 100.0f0)
        _TestGalleryRecorder.tl_move!(tl, 1, 5, 200.0f0, 300.0f0)
        _TestGalleryRecorder.tl_click!(tl, 6; x = 200.0f0, y = 300.0f0)
        _TestGalleryRecorder.tl_drag!(tl, 10, 14, (200.0f0, 300.0f0), (400.0f0, 300.0f0))
        _TestGalleryRecorder.tl_key!(tl, 16, KEY_SPACE)

        inp = InputState()
        ui = UIContext(empty_sdf_atlas(), inp)
        list = DrawList(256)

        _TestGalleryRecorder.apply_timeline!(tl, inp, ui, 1)
        @test inp.mouse_x == 100.0f0 && inp.mouse_y == 100.0f0
        _TestGalleryRecorder.apply_timeline!(tl, inp, ui, 5)
        @test inp.mouse_x == 200.0f0 && inp.mouse_y == 300.0f0
        _TestGalleryRecorder.apply_timeline!(tl, inp, ui, 6)
        @test inp.mouse_clicked == true && inp.mouse_down == true
        @test tl.ripple_age == 0
        _TestGalleryRecorder.apply_timeline!(tl, inp, ui, 10)
        @test inp.mouse_clicked == true && inp.mouse_down == true
        _TestGalleryRecorder.apply_timeline!(tl, inp, ui, 12)
        @test inp.mouse_clicked == false && inp.mouse_down == true
        @test 290.0f0 < inp.mouse_x < 310.0f0
        _TestGalleryRecorder.apply_timeline!(tl, inp, ui, 16)
        @test inp.last_key == KEY_SPACE

        reset!(list)
        _TestGalleryRecorder.draw_cursor_overlay!(list, tl)
        @test Int(list.count) >= 4

        # Verify _tab_center matches ui_tab_bar! geometry (origin r.x, pad 24, gap 6)
        labels = ["One", "Two", "Three"]
        tbar_id = widget_id("tg_tab_geom")
        reset!(list)
        begin_frame!(ui, Rect(0.0f0, 0.0f0, 640.0f0, 200.0f0), 0.016f0)
        ui_tab_bar!(ui, tbar_id, Int32(1), labels; height = 32.0f0)
        end_frame!(ui, list)
        r = widget_rect(ui, tbar_id)
        w1 = measure_text_width(ui.atlas, labels[1], ui.theme.font_sm) + 24.0f0
        w2 = measure_text_width(ui.atlas, labels[2], ui.theme.font_sm) + 24.0f0
        cx2, cy2 = _TestGalleryRecorder._tab_center(ui, tbar_id, labels, 2)
        @test cx2 ≈ (r.x + w1 + 6.0f0 + w2 * 0.5f0)
        @test cy2 ≈ (r.y + r.h * 0.5f0)
    end
end
