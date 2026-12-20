using Test
using TOML
using Strata

module _TestOrbitalStudio
    using Strata
    include(joinpath(@__DIR__, "..", "examples", "orbital_studio", "studio.jl"))

    function frame!(list, app, ui, metrics)
        step_studio!(app, ui.input, 1f0 / 60f0, 1680f0, 1020f0)
        build_studio_frame!(list, app, ui, 1680f0, 1020f0, metrics)
    end
end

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

module _TestParticleLife
    using Strata
    include(joinpath(@__DIR__, "..", "examples", "particle_life", "plife_app.jl"))
end

module _TestStarshipConsole
    using Strata
    include(joinpath(@__DIR__, "..", "examples", "starship_console", "console_app.jl"))
end

module _TestWidgetGallery
    using Strata
    include(joinpath(@__DIR__, "..", "examples", "gallery", "gallery_app.jl"))
end

@testset "Showcase Gallery & ElementViewer" begin
    @testset "Desktop demo density and zoom" begin
        ui = UIContext(empty_sdf_atlas(), InputState())
        theme = dark_theme()
        ui.ui_scale = 1.25f0
        for (w, h, density) in ((900f0, 800f0, DENSITY_COMPACT),
                                (1920f0, 700f0, DENSITY_COMPACT),
                                (1920f0, 1080f0, DENSITY_COMFORTABLE),
                                (1280f0, 800f0, DENSITY_STANDARD))
            for dpi in (1f0, 1.5f0, 2f0)
                ui.input.dpi_scale = dpi
                _TestWidgetGallery.demo_theme!(ui, theme, w, h)
                @test ui.tokens.density == density
                @test ui.theme.font_md == scale_theme(theme, 1.25f0).font_md
                @test (@allocated _TestWidgetGallery.demo_theme!(ui, theme, w, h)) == 0
            end
        end
    end

    @testset "ElementViewer physics, interaction & 0 B/frame" begin
        @test length(_TestElementViewer.ELEMENT_TABLE) == 118
        @test [e.number for e in _TestElementViewer.ELEMENT_TABLE] == Int32.(1:118)

        # Grid uniqueness, f-block rows, and no element on placeholder slots (3,6) / (3,7)
        coords = Set{Tuple{Int32, Int32}}()
        for e in _TestElementViewer.ELEMENT_TABLE
            @test 1 <= e.column <= 18
            @test 1 <= e.row <= 9
            @test !((e.column == Int32(3) && e.row == Int32(6)) || (e.column == Int32(3) && e.row == Int32(7)))
            if 57 <= e.number <= 71
                @test e.row == Int32(8)
                @test 4 <= e.column <= 18
            elseif 89 <= e.number <= 103
                @test e.row == Int32(9)
                @test 4 <= e.column <= 18
            end
            push!(coords, (e.column, e.row))
        end
        @test length(coords) == 118

        st = _TestElementViewer.ElementViewerState()
        @test sum(st.counts) == Int32(118)

        # Room temperature (298.15 K): Br (35), Hg (80) liquid; Fe (26), Ga (31), Cs (55), W (74), La (57), U (92), Og (118) solid; H (1), He (2), N (7), Rn (86) gas
        @test st.phases[35]  == _TestElementViewer.PHASE_LIQUID
        @test st.phases[80]  == _TestElementViewer.PHASE_LIQUID
        @test st.phases[26]  == _TestElementViewer.PHASE_SOLID
        @test st.phases[31]  == _TestElementViewer.PHASE_SOLID
        @test st.phases[55]  == _TestElementViewer.PHASE_SOLID
        @test st.phases[74]  == _TestElementViewer.PHASE_SOLID
        @test st.phases[57]  == _TestElementViewer.PHASE_SOLID
        @test st.phases[92]  == _TestElementViewer.PHASE_SOLID
        @test st.phases[118] == _TestElementViewer.PHASE_SOLID
        @test st.phases[1]   == _TestElementViewer.PHASE_GAS
        @test st.phases[2]   == _TestElementViewer.PHASE_GAS
        @test st.phases[7]   == _TestElementViewer.PHASE_GAS
        @test st.phases[86]  == _TestElementViewer.PHASE_GAS

        # 300 K: Hg (80), Br (35) liquid
        _TestElementViewer.ev_set_temperature!(st, 300.0)
        @test st.phases[80] == _TestElementViewer.PHASE_LIQUID
        @test st.phases[35] == _TestElementViewer.PHASE_LIQUID
        @test sum(st.counts) == Int32(118)

        # ~302 K: Cs (55) melts -> Liquid, Ga (31) still Solid
        _TestElementViewer.ev_set_temperature!(st, 302.0)
        @test st.phases[55] == _TestElementViewer.PHASE_LIQUID
        @test st.phases[31] == _TestElementViewer.PHASE_SOLID

        # ~310 K: Ga (31) melts -> Liquid
        _TestElementViewer.ev_set_temperature!(st, 310.0)
        @test st.phases[31] == _TestElementViewer.PHASE_LIQUID

        # 77.36 K: N2 is at its boiling point (kelvin >= boil_k -> Gas), Ar (18) is Solid
        _TestElementViewer.ev_set_temperature!(st, 77.36)
        @test st.phases[7]  == _TestElementViewer.PHASE_GAS
        @test st.phases[18] == _TestElementViewer.PHASE_SOLID
        @test sum(st.counts) == Int32(118)

        # 2.0 K: He (2) has no solid at 1 atm -> Liquid
        _TestElementViewer.ev_set_temperature!(st, 2.0)
        @test st.phases[2] == _TestElementViewer.PHASE_LIQUID

        # 1811 K: Iron melts -> Liquid, Carbon (6) -> Solid, U (92) -> Liquid
        _TestElementViewer.ev_set_temperature!(st, 1811.0)
        @test st.phases[26] == _TestElementViewer.PHASE_LIQUID
        @test st.phases[6]  == _TestElementViewer.PHASE_SOLID
        @test st.phases[92] == _TestElementViewer.PHASE_LIQUID
        @test sum(st.counts) == Int32(118)

        # 3000 K: Tungsten (74) -> Solid
        _TestElementViewer.ev_set_temperature!(st, 3000.0)
        @test st.phases[74] == _TestElementViewer.PHASE_SOLID

        # Fr (87) & Og (118) sane deterministic behavior + NaN/Inf safety across all 118 elements
        _TestElementViewer.ev_set_temperature!(st, 400.0)
        @test st.phases[87]  == _TestElementViewer.PHASE_LIQUID
        @test st.phases[118] == _TestElementViewer.PHASE_LIQUID
        _TestElementViewer.ev_set_temperature!(st, 1000.0)
        @test st.phases[87]  == _TestElementViewer.PHASE_GAS
        @test st.phases[118] == _TestElementViewer.PHASE_GAS
        for el in _TestElementViewer.ELEMENT_TABLE
            for tk in (0.0, 298.15, 5772.0, 30_000.0, NaN, Inf)
                frac = _TestElementViewer.ev_ionized_fraction(el, tk)
                @test isfinite(frac) && 0.0 <= frac <= 1.0
                ph = _TestElementViewer.ev_phase_at(el, tk)
                @test ph in (_TestElementViewer.PHASE_SOLID, _TestElementViewer.PHASE_LIQUID,
                             _TestElementViewer.PHASE_GAS, _TestElementViewer.PHASE_PLASMA)
            end
        end

        # 25,000 K: Hydrogen, Uranium, Oganesson -> Plasma
        _TestElementViewer.ev_set_temperature!(st, 25_000.0)
        @test st.phases[1]   == _TestElementViewer.PHASE_PLASMA
        @test st.phases[92]  == _TestElementViewer.PHASE_PLASMA
        @test st.phases[118] == _TestElementViewer.PHASE_PLASMA
        @test sum(st.counts) == Int32(118)

        # Keyboard controls
        inp = InputState()
        ui = UIContext(empty_sdf_atlas(), inp)
        list = DrawList(16384)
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

        # Mouse click on Iron (26), f-block (57, 71, 89, 92, 103), and Og (118)
        for z_hit in (26, 35, 57, 71, 89, 92, 103, 118)
            tx, ty = _TestElementViewer.ev_tile_center(wf, hf, z_hit)
            inp.mouse_x = tx; inp.mouse_y = ty; inp.mouse_clicked = true
            _TestElementViewer.step_element_viewer!(st, inp, 0.016f0, wf, hf)
            inp.mouse_clicked = false
            @test st.selected == Int32(z_hit)
        end

        # Square tile property, non-overlap, in-bounds, and hit-testing across window sizes
        b_fe = _TestElementViewer.ev_tile_bounds(Int32(8), Int32(4))
        @test 0.95f0 <= (b_fe.w / b_fe.h) <= 1.05f0
        for (ww, wh) in ((1920.0f0, 1200.0f0), (1280.0f0, 800.0f0), (960.0f0, 540.0f0), (800.0f0, 1000.0f0))
            sc_v, l_v, t_v = _TestElementViewer.ev_viewport(ww, wh)
            @test sc_v ≈ min(ww / _TestElementViewer.EV_VIEW_W, wh / _TestElementViewer.EV_VIEW_H)
            @test l_v >= 0.0f0 && t_v >= 0.0f0

            rects = [_TestElementViewer.ev_tile_rect(ww, wh, idx) for idx in 1:118]
            for r in rects
                @test 0.95f0 <= (r.w / r.h) <= 1.05f0
                @test r.x >= -1.0f-3 && r.y >= -1.0f-3
                @test r.x + r.w <= ww + 1.0f-3 && r.y + r.h <= wh + 1.0f-3
            end
            all_boxes = vcat(
                rects,
                [
                    _TestElementViewer.ev_tile_screen_rect(ww, wh, Int32(3), Int32(6)),
                    _TestElementViewer.ev_tile_screen_rect(ww, wh, Int32(3), Int32(7)),
                ],
            )
            for i in 1:length(all_boxes), j in (i + 1):length(all_boxes)
                a = all_boxes[i]; b = all_boxes[j]
                ox = min(a.x + a.w, b.x + b.w) - max(a.x, b.x)
                oy = min(a.y + a.h, b.y + b.h) - max(a.y, b.y)
                @test !(ox > 1.0f-3 && oy > 1.0f-3)
            end

            for z_chk in (35, 92, 118)
                cx_v, cy_v = _TestElementViewer.ev_tile_center(ww, wh, z_chk)
                inp.mouse_x = cx_v; inp.mouse_y = cy_v; inp.mouse_clicked = true
                _TestElementViewer.step_element_viewer!(st, inp, 0.016f0, ww, wh)
                inp.mouse_clicked = false
                @test st.selected == Int32(z_chk)
            end
        end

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

    @testset "Live science gallery" begin
        P = _TestGalleryRecorder._GalPelagic
        F = _TestGalleryRecorder._GalFlux
        input = InputState()
        ui = UIContext(Strata._load_app_atlas(AppConfig()), input)
        list = DrawList(16384)
        metrics = AppMetrics()
        app = P.Survey()
        function frame(x = 0, y = 0, click = false, key = 0)
            input.mouse_x, input.mouse_y = x, y
            input.mouse_clicked = click
            input.last_key = key
            P.advance!(app, input, 0.016f0, 1320f0, 820f0)
            P.render!(list, app, ui, 1320f0, 820f0, metrics)
        end
        frame()
        before = app.texture.version
        @test (@allocated frame()) == 0
        @test app.texture.version == before
        frame(40, 20, true)
        frame(60, 55, true)
        frame(60, 55)
        @test (@allocated frame(60, 55)) == 0
        frame(280, 87, true)
        @test app.selected == 2 && app.texture.version > before
        @test !app.pinned
        frame(500, 280, true)
        @test app.pinned
        saved = (app.x, app.y)
        frame(410, 20, true)
        frame(410, 55, true)
        frame(410, 55)
        frame(640, 55, true)
        @test app.marks[1].area == 2
        frame(0, 0, false, 51)
        frame(350, 195, true)
        @test app.selected == 3 && (app.x, app.y) != saved
        frame(410, 20, true)
        frame(410, 86, true)
        frame(410, 86)
        frame(640, 86, true)
        @test app.selected == 2 && app.pinned && (app.x, app.y) == saved
        frame(1100, 510, true)
        @test !app.pinned
        frame(0, 0, false, 32)
        @test !app.running
        frame(0, 0, false, 51)
        @test app.selected == 3
        @test all(d -> 10 <= d <= 340, app.relief)
        @test length(unique(app.texture.pixels)) > 100

        pack = F.Pack()
        function flux_frame(x, y, click)
            input.mouse_x, input.mouse_y = x, y
            input.mouse_clicked = click
            input.last_key = 0
            F.advance!(pack, input, 0.06f0, 1320f0, 820f0)
            F.render!(list, pack, ui, 1320f0, 820f0, metrics)
        end
        flux_frame(645, 210, true)
        flux_frame(1050, 416, true)
        @test pack.fault == 5 && pack.selected == 5
        for _ in 1:200
            flux_frame(0, 0, false)
        end
        @test pack.peak == pack.temps[5] > 90
        @test (@allocated flux_frame(0, 0, false)) == 0
        flux_frame(1050, 475, true)
        for _ in 1:200
            flux_frame(0, 0, false)
        end
        @test pack.fault == 5 && pack.peak < 40
        flux_frame(1040, 40, true)
        generation = pack.image.source.generation
        flux_frame(785, 126, true)
        @test pack.palette == 2 && pack.image.source.generation == generation
        for name in ("pelagic", "flux")
            site = joinpath(@__DIR__, "..", "docs", "src", "assets", "demos", name)
            @test read(joinpath(site, "app.wasm"))[1:4] == UInt8[0, 97, 115, 109]
            @test filesize(joinpath(site, "atlas.bin.gz")) > 0
        end
    end

    @testset "Orbital Studio navigation and motion" begin
        studio = _TestOrbitalStudio.StudioApp(1)
        input = InputState()
        ui = UIContext(Strata._load_app_atlas(AppConfig()), input)
        list = DrawList(65536)
        metrics = AppMetrics()
        for (i, key) in enumerate((KEY_1, KEY_2, KEY_3, KEY_4))
            input.last_key = key
            _TestOrbitalStudio.frame!(list, studio, ui, metrics)
            @test studio.view_drawn == i
            input.last_key = Int32(0)
            @test (@allocated _TestOrbitalStudio.frame!(list, studio, ui, metrics)) == 0
            @test list.count > 0
        end
        before = studio.tog[1]
        input.mouse_x = 100f0
        input.mouse_y = 225f0
        input.mouse_clicked = true
        _TestOrbitalStudio.frame!(list, studio, ui, metrics)
        @test studio.tog[1] != before
        input.mouse_x = 385f0
        input.mouse_y = 50f0
        _TestOrbitalStudio.frame!(list, studio, ui, metrics)
        @test studio.view_drawn == 1
        input.mouse_x, input.mouse_y = 192.5f0, 25f0
        studio.view = 4
        _TestOrbitalStudio.desktop_studio_frame!(list, studio, ui, 840f0, 510f0, metrics)
        @test studio.view_drawn == 1
        @test (input.mouse_x, input.mouse_y) == (192.5f0, 25f0)
        @test (@allocated _TestOrbitalStudio.desktop_studio_frame!(list, studio, ui, 840f0, 510f0, metrics)) == 0
        site = joinpath(@__DIR__, "..", "docs", "src", "assets", "demos", "orbital_studio")
        @test read(joinpath(site, "studio.wasm"))[1:4] == UInt8[0, 97, 115, 109]
        @test filesize(joinpath(site, "atlas.bin.gz")) > 0
    end

    @testset "Meridian pairs metric cards at tablet widths" begin
        ui = UIContext(Strata._load_app_atlas(AppConfig()), InputState())
        app = _TestGalleryRecorder._GalMeridian.Meridian()
        list, metrics = DrawList(65536), AppMetrics()
        for w in (720f0, 820f0, 960f0, 980f0)
            _TestGalleryRecorder._GalMeridian.build_meridian!(list, app, ui, w, 800f0, metrics)
            cards = ntuple(i -> widget_rect(ui, widget_id(i, widget_id("metric"))), 4)
            @test cards[1].y == cards[2].y
            @test cards[3].y == cards[4].y
            @test w < 980f0 ? cards[3].y > cards[1].y : cards[3].y == cards[1].y
        end
    end

    @testset "Meridian web assets" begin
        site = joinpath(@__DIR__, "..", "docs", "src", "assets", "demos", "meridian")
        @test read(joinpath(site, "meridian.wasm"))[1:4] == UInt8[0, 97, 115, 109]
        @test filesize(joinpath(site, "atlas.bin.gz")) > 0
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

        has_ffprobe = Sys.which("ffprobe") !== nothing
        for s in scenes
            src_path = joinpath(root, s["source"])
            vid_path = joinpath(root, s["video"])
            pos_path = joinpath(root, s["poster"])
            @test isfile(src_path)
            @test isfile(vid_path) && filesize(vid_path) > 4000
            @test filesize(vid_path) < 3_145_728 # < 3 MiB
            @test isfile(pos_path) && filesize(pos_path) > 500
            @test !haskey(s, "lines")
            @test haskey(s, "width") && haskey(s, "height")
            @test s["width"] >= _TestGalleryPages.GALLERY_MIN_WIDTH
            @test s["height"] >= _TestGalleryPages.GALLERY_MIN_HEIGHT
            if has_ffprobe
                vinfo = _TestGalleryPages._probe_media_stream(vid_path)
                pinfo = _TestGalleryPages._probe_media_stream(pos_path)
                @test vinfo !== nothing && pinfo !== nothing
                @test _TestGalleryPages._valid_square_sar(vinfo.sar)
                @test _TestGalleryPages._valid_square_sar(pinfo.sar)
                @test vinfo.width == s["width"] && vinfo.height == s["height"]
                @test pinfo.width == s["width"] && pinfo.height == s["height"]
            end
            blocks = _TestGalleryPages.resolve_function_blocks(src_path, String[String(f) for f in s["functions"]])
            @test !isempty(blocks)
        end

        # Unit checks for SAR / ffprobe CSV parser
        @test _TestGalleryPages._valid_square_sar("1:1")
        @test _TestGalleryPages._valid_square_sar("N/A")
        @test !_TestGalleryPages._valid_square_sar("4:3")
        @test _TestGalleryPages._parse_ffprobe_csv("1920,1080,1:1\n") == (width = 1920, height = 1080, sar = "1:1")
        @test _TestGalleryPages._parse_ffprobe_csv("bad") === nothing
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
                meridian = read(joinpath(tmp_out, "meridian.md"), String)
                @test occursin("$(expected_prefix)assets/gallery/meridian.mp4", meridian)
                @test occursin("(@ref meridian_inspection)", meridian)
                @test occursin("function meridian_theme(", meridian)
                @test occursin("function build_meridian!(", meridian)
                for name in ("pelagic", "flux", "orbital_studio", "meridian")
                    live_path = "assets/demos/$(name)/index.html"
                    @test occursin("href=\"../$(live_path)\"", idx_md)
                    scene_id = replace(name, '_' => '-')
                    demo = read(joinpath(tmp_out, "$(scene_id).md"), String)
                    @test occursin("href=\"$(expected_prefix)$(live_path)\"", demo)
                end
                for s in scenes
                    id = s["id"]
                    @test occursin(id, idx_md)
                    md = read(joinpath(tmp_out, "$(id).md"), String)
                    @test occursin("<video autoplay loop muted playsinline", md)
                    @test occursin("class=\"sg-gallery-video\"", md)
                    @test occursin("style=\"aspect-ratio: $(s["width"]) / $(s["height"]);\"", md)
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

        # Verify scale_draw_list! HiDPI scaling across primitives and packed payloads
        slist = DrawList(32)
        draw!(slist, Rect(10.0f0, 20.0f0, 30.0f0, 40.0f0), Fill(rgba(255, 0, 0)))
        draw!(slist, Rect(10.0f0, 20.0f0, 30.0f0, 40.0f0), Stroke(rgba(0, 255, 0), 1.0f0))
        draw!(slist, RoundedRect(5.0f0, 6.0f0, 20.0f0, 10.0f0, 4.0f0), Fill(rgba(0, 0, 255)))
        draw!(slist, Circle(12.0f0, 14.0f0, 8.0f0), Fill(rgba(255, 255, 255)))
        draw!(slist, Line(Vec2(1.0f0, 2.0f0), Vec2(3.0f0, 4.0f0)), Stroke(rgba(255, 255, 255), 2.0f0))
        draw!(slist, SDFGlyph(10.2f0, 20.4f0, 16.0f0, UInt8('A'), UInt8(0)), Fill(rgba(255, 255, 255)))
        tex = Texture2D(2, 2)
        slot = push_texture!(slist, tex)
        draw!(slist, SpriteQuad(4.0f0, 6.0f0, 8.0f0, 10.0f0, slot, 0.1f0, 0.2f0, 0.8f0, 0.9f0, 0.5f0), Fill(rgba(255, 255, 255)))
        draw!(slist, Strata.DropShadow(10.0f0, 20.0f0, 30.0f0, 40.0f0, 6.0f0, 8.0f0, 2.0f0, 2.0f0, 4.0f0, false), Fill(rgba(0, 0, 0, 128)))
        draw!(slist, Strata.BackdropBlur(10.0f0, 20.0f0, 30.0f0, 40.0f0, 6.0f0, 10.0f0, 0.05f0, 1.2f0, UInt8(180), UInt8(0), false), Fill(rgba(20, 30, 40)))
        Strata.set_rounded_clip!(slist, 2.0f0, 4.0f0, 10.0f0, 12.0f0, 3.0f0)

        uv4_before = slist.commands[7].p4
        uv5_before = slist.commands[7].p5
        grain_before = slist.commands[9].p5

        _TestGalleryRecorder.scale_draw_list!(slist, 1.5f0)
        @test slist.commands[1].p0 == 15.0f0 && slist.commands[1].p2 == 45.0f0
        @test slist.commands[2].aux == 2.0f0 # round(1.0 * 1.5)
        @test slist.commands[3].aux == 6.0f0 # radius 4 * 1.5
        @test slist.commands[4].p2 == 12.0f0 # radius 8 * 1.5
        @test slist.commands[5].aux == 3.0f0 # line width 2 * 1.5
        @test slist.commands[6].p0 == 15.0f0 && slist.commands[6].aux == 24.0f0
        @test slist.commands[7].p0 == 6.0f0 && slist.commands[7].p4 == uv4_before && slist.commands[7].p5 == uv5_before && slist.commands[7].aux == 0.5f0
        @test Strata._unpack_i8_px(slist.commands[8]._pad1) == 3.0f0
        @test Strata._unpack_i8_px(slist.commands[8]._pad2) == 6.0f0
        @test slist.commands[9].p4 == 15.0f0 && slist.commands[9].p5 == grain_before
        @test slist.commands[10].p0 == 3.0f0 && slist.commands[10].aux == 4.5f0

        p0_before = slist.commands[1].p0
        _TestGalleryRecorder.scale_draw_list!(slist, 1.0f0)
        @test slist.commands[1].p0 == p0_before
    end

    @testset "ParticleLife flagship invariants (determinism, wrap, presets, 0 B/step)" begin
        c1 = _TestParticleLife.PLifeControl(; seed = UInt32(0xabcdef01))
        b1 = SnapshotBridge(_TestParticleLife.PLifeSnapshot(), _TestParticleLife.PLifeSnapshot(), _TestParticleLife.PLifeSnapshot())
        c2 = _TestParticleLife.PLifeControl(; seed = UInt32(0xabcdef01))
        b2 = SnapshotBridge(_TestParticleLife.PLifeSnapshot(), _TestParticleLife.PLifeSnapshot(), _TestParticleLife.PLifeSnapshot())
        for _ in 1:15
            _TestParticleLife.step_plife!(b1, c1, 0.016)
            _TestParticleLife.step_plife!(b2, c2, 0.016)
        end
        @test c1.xs == c2.xs && c1.ys == c2.ys
        @test 0.0 <= _TestParticleLife._wrap_coord(-0.25, _TestParticleLife.PLIFE_W) < _TestParticleLife.PLIFE_W
        @test 0.0 <= _TestParticleLife._wrap_coord(_TestParticleLife.PLIFE_H + 0.25, _TestParticleLife.PLIFE_H) < _TestParticleLife.PLIFE_H
        for p in (Int32(1), Int32(2), Int32(3), Int32(4), Int32(6))
            _TestParticleLife._apply_plife_preset!(c1, p)
            @test all(v -> isfinite(v) && -1.0 <= v <= 1.0, c1.rules)
        end
        c1.active_n[] = Int32(2000)
        _TestParticleLife.step_plife!(b1, c1, 0.016)
        @test (@allocated _TestParticleLife.step_plife!(b1, c1, 0.016)) == 0

        # Integer slider readout & Trails toggle settling
        inp_pl = InputState()
        ui_pl = UIContext(empty_sdf_atlas(), inp_pl)
        list_pl = DrawList(16384)
        app_pl = _TestParticleLife.PLifeAppState()
        for _ in 1:25
            _TestParticleLife.build_plife_frame!(list_pl, app_pl, ui_pl, 1280.0f0, 800.0f0)
        end
        @test (@allocated _TestParticleLife.build_plife_frame!(list_pl, app_pl, ui_pl, 1280.0f0, 800.0f0)) == 0
        sld_idx = findfirst(k -> k == Strata.NODE_SLIDER, [ui_pl.layout.nodes[i].kind for i in 1:Int(ui_pl.layout.count)])
        @test sld_idx !== nothing
        @test (ui_pl.layout.nodes[sld_idx].flags & Strata.NODE_FLAG_IS_INT) != 0x00
        trails_slot = Strata.state_find_slot(ui_pl.store, Strata._scoped_id(ui_pl, widget_id("pl_trails_tog")))
        map_slot = Strata.state_find_slot(ui_pl.store, Strata._scoped_id(ui_pl, widget_id("pl_hm_tog")))
        @test trails_slot > 0 && ui_pl.store.entries[trails_slot].active_t > 0.9f0
        @test map_slot > 0 && ui_pl.store.entries[map_slot].active_t < 0.1f0
    end

    @testset "Starship Console (power budget, alert state, telemetry & 0 B/frame)" begin
        sc = _TestStarshipConsole.StarshipConsoleState()
        inp = InputState()
        ui = UIContext(empty_sdf_atlas(), inp)
        list = DrawList(16384)
        wf, hf = 1280.0f0, 800.0f0

        # Power budget clamping (over-budget, negative, NaN/Inf)
        _TestStarshipConsole.set_starship_power!(sc, 1, 80.0f0)
        total1 = sc.power_shields + sc.power_reactor + sc.power_weapons + sc.power_engines
        @test 0.0f0 <= sc.power_shields <= 100.0f0
        @test total1 <= 100.0f0 + 1.0f-4

        _TestStarshipConsole.set_starship_power!(sc, 3, NaN32)
        @test sc.power_weapons == 0.0f0
        _TestStarshipConsole.set_starship_power!(sc, 2, Inf32)
        @test sc.power_reactor == 0.0f0
        _TestStarshipConsole.set_starship_power!(sc, 4, -25.0f0)
        @test sc.power_engines == 0.0f0

        for p in (1, 2, 3)
            _TestStarshipConsole.apply_starship_power_preset!(sc, p)
            @test sc.power_shields + sc.power_reactor + sc.power_weapons + sc.power_engines ≈ 100.0f0
        end

        # Alert state transitions & GlassStyle
        @test isbitstype(GlassStyle)
        g_green = _TestStarshipConsole._starship_glass_style(_TestStarshipConsole.STARSHIP_ALERT_GREEN, 0.0f0)
        g_red = _TestStarshipConsole._starship_glass_style(_TestStarshipConsole.STARSHIP_ALERT_RED, 0.0f0)
        @test g_green.tint != g_red.tint
        @test g_green.border_hi != g_red.border_hi

        inp.last_key = KEY_3
        _TestStarshipConsole.step_starship_console!(sc, inp, 0.016f0, wf, hf)
        @test sc.alert_level == _TestStarshipConsole.STARSHIP_ALERT_RED
        inp.last_key = KEY_1
        _TestStarshipConsole.step_starship_console!(sc, inp, 0.016f0, wf, hf)
        @test sc.alert_level == _TestStarshipConsole.STARSHIP_ALERT_GREEN
        inp.last_key = Int32(0)

        # Steady-state 0 B/frame check
        function _sc_step_and_build!(l, s, u, w, h)
            _TestStarshipConsole.step_starship_console!(s, u.input, 0.016f0, w, h)
            _TestStarshipConsole.build_starship_frame!(l, s, u, w, h)
            return Int(l.count)
        end
        for _ in 1:3
            _sc_step_and_build!(list, sc, ui, wf, hf)
        end
        cnt = _sc_step_and_build!(list, sc, ui, wf, hf)
        @test cnt > 500
        @test (@allocated _sc_step_and_build!(list, sc, ui, wf, hf)) == 0
    end

    @testset "ui_slider! is_int readout (finite, NaN, Inf, Int32 saturation, 0 B)" begin
        function _emit_int_slider!(u::UIContext, l::DrawList, val::Float32, lo::Float32, hi::Float32)::String
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 400.0f0, 120.0f0), 0.016f0)
            ui_slider!(u, widget_id("tg_int_sld"), "Count", val, lo, hi; is_int = true)
            end_frame!(u, l)
            chars = Char[]
            for i in 1:Int(l.count)
                c = l.commands[i]
                c.kind == Strata.CMD_GLYPH && push!(chars, Char(c.extra))
            end
            return String(chars)
        end

        ui_e = UIContext(empty_sdf_atlas(), InputState())
        list_e = DrawList(1024)

        txt_fin = _emit_int_slider!(ui_e, list_e, 1500.0f0, 0.0f0, 2400.0f0)
        @test occursin("1500", txt_fin)
        @test !occursin("1500.00", txt_fin)

        txt_nan = _emit_int_slider!(ui_e, list_e, NaN32, 0.0f0, 100.0f0)
        @test occursin("NaN", txt_nan)

        txt_pinf = _emit_int_slider!(ui_e, list_e, Inf32, -Inf32, Inf32)
        @test occursin("Inf", txt_pinf) && !occursin("-Inf", txt_pinf)

        txt_ninf = _emit_int_slider!(ui_e, list_e, -Inf32, -Inf32, Inf32)
        @test occursin("-Inf", txt_ninf)

        txt_big_pos = _emit_int_slider!(ui_e, list_e, 3.0f9, -1.0f21, 1.0f21)
        @test occursin("2147483647", txt_big_pos)
        txt_huge_pos = _emit_int_slider!(ui_e, list_e, 1.0f20, -1.0f21, 1.0f21)
        @test occursin("2147483647", txt_huge_pos)

        txt_big_neg = _emit_int_slider!(ui_e, list_e, -3.0f9, -1.0f21, 1.0f21)
        @test occursin("-2147483648", txt_big_neg)
        txt_huge_neg = _emit_int_slider!(ui_e, list_e, -1.0f20, -1.0f21, 1.0f21)
        @test occursin("-2147483648", txt_huge_neg)

        # Steady-state 0 B/frame with a loaded SDF font atlas
        sdf_atlas = load_sdf_font(default_system_font_path(); base_px = 40, atlas_size = 1024)
        ui_s = UIContext(sdf_atlas, InputState())
        function _emit_sdf_once!(u::UIContext, l::DrawList, val::Float32, lo::Float32, hi::Float32)::Int
            reset!(l)
            begin_frame!(u, Rect(0.0f0, 0.0f0, 400.0f0, 120.0f0), 0.016f0)
            ui_slider!(u, widget_id("tg_int_sld_sdf"), "Count", val, lo, hi; is_int = true)
            end_frame!(u, l)
            return Int(l.count)
        end
        for v in (1500.0f0, NaN32, Inf32, -Inf32, 1.0f20, -1.0f20)
            @test _emit_sdf_once!(ui_s, list_e, v, -1.0f21, 1.0f21) > 0
        end
        @test (@allocated _emit_sdf_once!(ui_s, list_e, 1500.0f0, 0.0f0, 2400.0f0)) == 0
        @test (@allocated _emit_sdf_once!(ui_s, list_e, NaN32, 0.0f0, 100.0f0)) == 0
        @test (@allocated _emit_sdf_once!(ui_s, list_e, 1.0f20, -1.0f21, 1.0f21)) == 0
    end

    @testset "Widget Gallery & Theme Playground (Tab 5, 0 B/frame)" begin
        atlas_g = empty_sdf_atlas()
        ui_g = UIContext(atlas_g, InputState())
        list_g = DrawList(16384)
        app_g = _TestWidgetGallery.GalleryAppState()
        metrics_g = AppMetrics()
        @test length(app_g.tab_labels) == 5
        @testset "Compact playback group" begin
            function frame!()
                _TestWidgetGallery.build_gallery_frame!(list_g, app_g, ui_g, 1280f0, 800f0, metrics_g)
            end
            function click!(name)
                r = widget_rect(ui_g, widget_id(name))
                @test r.w > 0f0 && r.h > 0f0
                ui_g.input.mouse_x = r.x + r.w / 2
                ui_g.input.mouse_y = r.y + r.h / 2
                ui_g.input.mouse_clicked = true
                frame!()
                ui_g.input.mouse_clicked = false
            end
            frame!()
            click!("gal_toggle_play")
            @test app_g.playing
            v = app_g.spin_val
            click!("gal_speed")
            @test app_g.playback_rate == 2 && app_g.spin_val == v + 2
            click!("gal_spin")
            @test !app_g.spin_st.editing
            app_g.locked = true
            v = app_g.spin_val
            click!("gal_rewind")
            @test app_g.playing && app_g.spin_val == v
            app_g.locked = false
            click!("gal_rewind")
            @test !app_g.playing && app_g.spin_val == 0.0
            click!("gal_seek")
            @test 0 < app_g.spin_val < 500
            ui_g.focus.focused_id = widget_id("gal_toggle_play")
            ui_g.input.last_key = KEY_SPACE
            frame!()
            ui_g.input.last_key = Int32(0)
            @test app_g.playing
            click!("gal_toggle_play")
            @test !app_g.playing
        end

        for ti in Int32(1):Int32(5)
            app_g.active_tab = ti
            for _ in 1:3
                _TestWidgetGallery.build_gallery_frame!(list_g, app_g, ui_g, 1280.0f0, 800.0f0, metrics_g)
            end
            @test Int(list_g.count) > 10
            @test Int(ui_g.style_depth) == 0
            @test (@allocated _TestWidgetGallery.build_gallery_frame!(list_g, app_g, ui_g, 1280.0f0, 800.0f0, metrics_g)) == 0
        end

        app_g.active_tab = Int32(5)
        for pidx in Int32(1):Int32(5)
            _TestWidgetGallery._gal_pg_sync_preset!(app_g.playground, pidx)
            app_g.playground.shadow_idx = Int32(clamp(Int(pidx), 1, 4))
            for _ in 1:3
                _TestWidgetGallery.build_gallery_frame!(list_g, app_g, ui_g, 1280.0f0, 800.0f0, metrics_g)
            end
            @test Int(ui_g.style_depth) == 0
            @test ui_g.theme == dark_theme()
            @test widget_rect(ui_g, widget_id("gal_pg_elev_card")).w > 0.0f0
            @test widget_rect(ui_g, widget_id("gal_pg_chip", widget_id(Int32(1)))).w > 0.0f0
            @test widget_rect(ui_g, widget_id("gal_pg_bgrp_h")).w > 0.0f0
            @test widget_rect(ui_g, widget_id("gal_pg_bgrp_v")).w > 0.0f0
            @test widget_rect(ui_g, widget_id("gal_pg_card_elev")).w > 0.0f0
            @test widget_rect(ui_g, widget_id("gal_pg_card_out")).w > 0.0f0
            @test widget_rect(ui_g, widget_id("gal_pg_card_glass")).w > 0.0f0
            @test (@allocated _TestWidgetGallery.build_gallery_frame!(list_g, app_g, ui_g, 1280.0f0, 800.0f0, metrics_g)) == 0
        end

        # Headless menu smoke exercises open File + Recent submenu, Theme checkable menu, and close at 0 B/frame
        app_gsm = _TestWidgetGallery.GalleryAppState()
        app_gsm.headless_menu_smoke = true
        ui_gsm = UIContext(atlas_g, InputState())
        list_gsm = DrawList(16384)
        metrics_gsm = AppMetrics()
        _gal_dd_count(u) = count(i -> u.overlays.items[i].kind == OVERLAY_DROPDOWN, 1:Int(u.overlays.count))
        for _ in 1:3
            _TestWidgetGallery.build_gallery_frame!(list_gsm, app_gsm, ui_gsm, 1280.0f0, 800.0f0, metrics_gsm)
        end
        @test _gal_dd_count(ui_gsm) == 2
        @test (@allocated _TestWidgetGallery.build_gallery_frame!(list_gsm, app_gsm, ui_gsm, 1280.0f0, 800.0f0, metrics_gsm)) == 0
        metrics_gsm.frame_count = Int64(6)
        for _ in 1:3
            _TestWidgetGallery.build_gallery_frame!(list_gsm, app_gsm, ui_gsm, 1280.0f0, 800.0f0, metrics_gsm)
        end
        @test _gal_dd_count(ui_gsm) == 1
        @test (@allocated _TestWidgetGallery.build_gallery_frame!(list_gsm, app_gsm, ui_gsm, 1280.0f0, 800.0f0, metrics_gsm)) == 0
        metrics_gsm.frame_count = Int64(12)
        _TestWidgetGallery.build_gallery_frame!(list_gsm, app_gsm, ui_gsm, 1280.0f0, 800.0f0, metrics_gsm)
        @test _gal_dd_count(ui_gsm) == 0
    end
end
