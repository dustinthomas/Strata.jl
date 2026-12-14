# Bake the ElementViewer atlas, write ES300 shaders, and compile ElementViewerWeb to WasmGC.
#   julia --project=examples/web/element_viewer examples/web/element_viewer/build.jl
# EV_OPT is O2 (fast default) or O3. WasmTarget 0.8.1 accepts Os, O2, O3, Oz.

using ElementViewerWeb
using Strata
using WasmTarget

const ROOT = normpath(joinpath(@__DIR__, "..", "..", ".."))
const OUT = get(ENV, "EV_WEB_OUT", joinpath(ROOT, "build", "web", "element_viewer"))

function _opt_level()::Symbol
    name = get(ENV, "EV_OPT", "O2")
    name in ("O2", "O3", "Os", "Oz") || error("EV_OPT must be O2, O3, Os, or Oz")
    return Symbol(name)
end

mkpath(OUT)

function write_web_shaders(dir::String)::Nothing
    mkpath(dir)
    pairs = (
        (GPU_SHADER_MAIN_VERT, "main.vert.glsl"),
        (GPU_SHADER_MAIN_FRAG, "main.frag.glsl"),
        (GPU_SHADER_KAWASE_VERT, "kawase.vert.glsl"),
        (GPU_SHADER_KAWASE_FRAG, "kawase.frag.glsl"),
    )
    for (kind, name) in pairs
        src = gpu_shader_source(kind, GPU_SHADER_ES300)
        startswith(src, "#version 300 es") || error("web shader " * name)
        write(joinpath(dir, name), src)
    end
    return nothing
end

write_web_shaders(joinpath(OUT, "gl"))

const BIN = joinpath(OUT, "ev_atlas.bin")
nbytes = ElementViewerWeb.write_glass_atlas_bin(BIN)
println("ev_atlas_bin bytes=", nbytes)

const E = ElementViewerWeb.EVState
entries = [
    WasmTarget.Entry(ElementViewerWeb.ev_new, (Int32, Int32, Int32)),
    WasmTarget.Entry(ElementViewerWeb.ev_frame, (E, Float32)),
    WasmTarget.Entry(ElementViewerWeb.ev_pointer, (E, Float32, Float32, Int32, Int32)),
    WasmTarget.Entry(ElementViewerWeb.ev_wheel, (E, Float32)),
    WasmTarget.Entry(ElementViewerWeb.ev_key, (E, Int32)),
    WasmTarget.Entry(ElementViewerWeb.ev_text, (E, Int32)),
    WasmTarget.Entry(ElementViewerWeb.ev_fps, (E, Float32)),
    WasmTarget.Entry(ElementViewerWeb.ev_selected, (E,)),
    WasmTarget.Entry(ElementViewerWeb.ev_temp, (E,)),
    WasmTarget.Entry(ElementViewerWeb.ev_paused, (E,)),
    WasmTarget.Entry(ElementViewerWeb.ev_mode, (E,)),
    WasmTarget.Entry(ElementViewerWeb.ev_changed, (E,)),
    WasmTarget.Entry(ElementViewerWeb.ev_set_cache, (E, Int32)),
    WasmTarget.Entry(ElementViewerWeb.ev_set_dirty, (E, Int32)),
    WasmTarget.Entry(ElementViewerWeb.ev_blit, (E,)),
    WasmTarget.Entry(ElementViewerWeb.ev_present, (E,)),
    WasmTarget.Entry(ElementViewerWeb.ev_set_draw, (E, Int32)),
    WasmTarget.Entry(ElementViewerWeb.ev_set_idle, (E, Int32)),
    WasmTarget.Entry(ElementViewerWeb.ev_draw, (E,)),
    WasmTarget.Entry(ElementViewerWeb.ev_export, (E,)),
    WasmTarget.Entry(ElementViewerWeb.ev_atlas_len, (E,)),
    WasmTarget.Entry(ElementViewerWeb.ev_push_pointer, (E, Float32, Float32, Int32, Int32)),
    WasmTarget.Entry(ElementViewerWeb.ev_push_wheel, (E, Float32)),
    WasmTarget.Entry(ElementViewerWeb.ev_push_key, (E, Int32)),
    WasmTarget.Entry(ElementViewerWeb.ev_push_key_mod, (E, Int32, Int32)),
    WasmTarget.Entry(ElementViewerWeb.ev_push_text, (E, Int32)),
    WasmTarget.Entry(ElementViewerWeb.ev_ring_drop, (E,)),
    WasmTarget.Entry(ElementViewerWeb.web_reserve, (Int32,)),
    WasmTarget.Entry(ElementViewerWeb.ev_resize, (E, Int32, Int32, Float32)),
]

cfg = WasmTarget.Config(optimize = true, opt_level = _opt_level())
const WASM = joinpath(OUT, "element_viewer.wasm")
t = @elapsed bytes = WasmTarget.compile(entries; config = cfg)
write(WASM, bytes)
println("ev_wasm bytes=", length(bytes), " compile_s=", round(t; digits = 1), " opt=", _opt_level())

const CHECK = joinpath(@__DIR__, "test", "check_wasm.mjs")
run(`node $CHECK $WASM $BIN`)
