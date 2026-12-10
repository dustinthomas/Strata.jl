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

        # 77.36 K: N2 at boiling point -> Gas/Liquid boundary, Ar (18) is Solid
        _TestElementViewer.ev_set_temperature!(st, 77.36)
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

    @testset "Gallery manifest & assets" begin
        root = normpath(joinpath(@__DIR__, ".."))
        manifest = TOML.parsefile(joinpath(root, "docs", "gallery.toml"))
        scenes = manifest["scenes"]
        @test length(scenes) >= 5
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
            a, b = Int(s["lines"][1]), Int(s["lines"][2])
            lines = readlines(src_path)
            @test 1 <= a <= b <= length(lines)
        end
    end

    @testset "Zero-drift page generator (prettyurls false & true)" begin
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
                    @test occursin("https://github.com/dustinthomas/Strata.jl/blob/master/$(s["source"])#L$(s["lines"][1])-L$(s["lines"][2])", md)
                    src_lines = readlines(joinpath(root, s["source"]))[Int(s["lines"][1]):Int(s["lines"][2])]
                    @test occursin(join(src_lines, "\n"), md)
                end
            end
        end
    end

    @testset "Scripted recorder Timeline & cursor overlay" begin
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
    end
end
