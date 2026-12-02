using Test
using Strata

@testset "M10-S4: SGUI1 Persistence, Live Julia Codegen & Read-Only CodeBuffer" begin
    sc = DesignScene("reactor_ui"; grid_px = 16.0f0)
    p_id = design_add_node!(sc, Int32(1), DW_PANEL, "main_panel", "Reactor \"Alpha\" \$1\\nLine2"; weight = 1.0f0)
    design_add_node!(sc, p_id, DW_SLIDER, "power_kw", "Power (kW)"; min_val = 0.0f0, max_val = 500.0f0, default_val = 120.0f0)
    design_add_node!(sc, p_id, DW_CHECKBOX, "interlock", "Interlock"; default_val = 1.0f0)
    fc_id = design_add_node!(sc, Int32(1), DW_FREE_CANVAS, "pid", "PID"; w = 320.0f0, h = 180.0f0, weight = 1.0f0)
    design_add_node!(sc, fc_id, DW_BUTTON, "purge", "Purge"; place = PLACE_FREE, rel_x = 16.0f0, rel_y = 24.0f0, w = 120.0f0, h = 32.0f0)

    # SGUI1 round-trip with escaped quotes & newlines
    txt = sgui_serialize(sc)
    @test startswith(txt, "SGUI1\n")
    sc2 = DesignScene("blank")
    @test sgui_deserialize!(sc2, txt)
    @test sc2.name == "reactor_ui"
    @test length(sc2.nodes) == length(sc.nodes)
    @test sc2.labels[sc2.nodes[2].label_idx] == "Reactor \"Alpha\" \$1\\nLine2"

    # Malformed, dangling-parent, and cycle rejection
    @test !sgui_deserialize!(sc2, "BADHDR\n")
    @test !sgui_deserialize!(sc2, "SGUI1\nnode id=1 parent=99 order=1 kind=VSTACK name=\"r\" label=\"r\"\n")
    @test !sgui_deserialize!(sc2, "SGUI1\nnode id=1 parent=0 order=1 kind=VSTACK name=\"r\" label=\"r\"\nnode id=2 parent=3 order=1 kind=LABEL name=\"a\" label=\"a\"\nnode id=3 parent=2 order=1 kind=LABEL name=\"b\" label=\"b\"\n")

    # Atomic file save & load (including overwrite of existing destination)
    sc3 = DesignScene("blank2")
    mktempdir() do td
        tmp_path = joinpath(td, "test_scene.sgui")
        @test sgui_save_file(tmp_path, sc)
        @test sgui_save_file(tmp_path, sc)
        @test sgui_load_file!(sc3, tmp_path)
    end
    @test length(sc3.nodes) == length(sc.nodes)

    # Live Julia codegen syntax-validity (Meta.parse)
    cb = CodeBuffer(""; capacity = 1024)
    cb.scroll_y = 42.0f0
    src = design_generate_julia!(cb, sc)
    @test cb.scroll_y == 42.0f0 # view-preserving!
    @test occursin("mutable struct Reactor_uiState", src)
    @test occursin("function build_reactor_ui_frame!", src)
    parsed = Meta.parse("begin\n" * src * "\nend")
    @test parsed isa Expr && parsed.head === :block

    # Duplicate widget names deduplicate struct fields & DW_GAUGE/DW_DROPDOWN/DW_PLOT emit real widgets and eval cleanly
    d2 = DesignScene("dup_eval")
    design_add_node!(d2, Int32(1), DW_SLIDER, "gain", "Gain 1"; min_val = 0.0f0, max_val = 10.0f0, default_val = 2.0f0)
    design_add_node!(d2, Int32(1), DW_SLIDER, "gain", "Gain 2"; min_val = 0.0f0, max_val = 10.0f0, default_val = 4.0f0)
    design_add_node!(d2, Int32(1), DW_GAUGE, "g1", "Chamber"; min_val = 0.0f0, max_val = 100.0f0, default_val = 50.0f0)
    design_add_node!(d2, Int32(1), DW_DROPDOWN, "dd1", "Mode")
    design_add_node!(d2, Int32(1), DW_PLOT, "pl1", "Trace")
    src2 = design_generate_julia(d2)
    @test occursin("gain::Float32", src2)
    @test occursin("gain_2::Float32", src2)
    @test occursin("ui_gauge!(", src2)
    @test occursin("ui_dropdown!(", src2)
    @test occursin("ui_plot!(", src2)
    mod_eval = Module(:SguiCodegenEvalTest)
    Core.eval(mod_eval, :(using Strata))
    Core.eval(mod_eval, Meta.parse("begin\n" * src2 * "\nend"))
    st_eval = Core.eval(mod_eval, :(Dup_evalState()))
    @test st_eval.gain == 2.0f0 && st_eval.gain_2 == 4.0f0
    ui_eval = UIContext(empty_sdf_atlas(), InputState())
    dl_eval = DrawList(2048)
    Base.invokelatest(mod_eval.build_dup_eval_frame!, dl_eval, st_eval, ui_eval, 640.0f0, 480.0f0)
    @test length(dl_eval) > 0

    # Override patch export
    atlas = empty_sdf_atlas()
    inp = InputState()
    ui = UIContext(atlas, inp)
    dev_set_override!(ui, DevOverride(UInt64(0x1234); mask = DEV_OVR_DX, dx = 16.0f0))
    patch = dev_export_override_patch!(cb, ui)
    @test occursin("dev_set_override!", patch)

    # read_only ui_code_editor! ignores typing
    list = DrawList(2048)
    request_focus!(ui, widget_id("ro_ce"))
    input_push_text!(inp, "XYZ")
    begin_frame!(ui, Rect(0.0f0, 0.0f0, 600.0f0, 400.0f0), 0.016f0)
    ch = ui_code_editor!(ui, widget_id("ro_ce"), cb; read_only = true)
    end_frame!(ui, list)
    @test !ch
end
