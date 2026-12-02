# Precompile execution workload for PackageCompiler.jl sysimage creation.
# Runs every concrete path in Strata so the sysimage contains native code
# for 100% of frame rendering, widgets, and primitive rasterization.

using Strata

let
    fb = Framebuffer(1280, 720)
    list = DrawList(16384)
    input = InputState()
    atlas = empty_sdf_atlas()
    ui = UIContext(atlas, input)
    work = TileWork(fb; ntiles = 4)
    mesh = MeshBuffer(1024, 3072, 16)
    st = Strata.DemoState(1280, 720; scene = 1, stress_count = 1500)

    for sc in (Int32(1), Int32(2), Int32(3), Int32(4))
        st.scene = sc
        Strata.step_demo!(st, input, 0.016f0, 1280.0f0, 720.0f0)
        Strata.render_demo!(fb, list, st, input, ui)
        execute_tiled!(fb, list, atlas, work)
        tessellate!(mesh, list, atlas, Int32(1280), Int32(720))
        Strata.record_frame_time!(st, 1.5f0, 0.016f0, Int32(0))
    end

    # Exercise direct strokes, clipping, and hit testing
    reset!(list)
    set_clip!(list, 0.0f0, 0.0f0, 640.0f0, 360.0f0)
    draw!(list, Rect(10.0f0, 10.0f0, 100.0f0, 60.0f0), Stroke(rgba(255, 255, 255), 2.0f0))
    draw!(list, RoundedRect(10.0f0, 10.0f0, 100.0f0, 60.0f0, 10.0f0), Stroke(rgba(255, 255, 255), 2.0f0))
    draw!(list, Circle(100.0f0, 100.0f0, 40.0f0), Stroke(rgba(255, 255, 255), 2.0f0))
    draw!(list, Triangle(Vec2(10.0f0, 10.0f0), Vec2(60.0f0, 10.0f0), Vec2(35.0f0, 60.0f0)), Stroke(rgba(255, 255, 255), 2.0f0))
    reset_clip!(list)
    execute!(fb, list)

    hit_test(Rect(0.0f0, 0.0f0, 10.0f0, 10.0f0), Vec2(5.0f0, 5.0f0))
    hit_test(RoundedRect(0.0f0, 0.0f0, 10.0f0, 10.0f0, 2.0f0), Vec2(5.0f0, 5.0f0))
    hit_test(Circle(5.0f0, 5.0f0, 5.0f0), Vec2(5.0f0, 5.0f0))
    hit_test(Triangle(Vec2(0.0f0, 0.0f0), Vec2(10.0f0, 0.0f0), Vec2(5.0f0, 10.0f0)), Vec2(5.0f0, 3.0f0))
end
