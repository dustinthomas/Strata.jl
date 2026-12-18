module ScienceWeb
const NAME = only(ARGS)
NAME in ("flux", "pelagic") || error("Expected flux or pelagic")
using Strata
import WasmTarget

const OUT = normpath(joinpath(@__DIR__, "../../../build/web", NAME))
const SOURCE = normpath(joinpath(@__DIR__, "../..", NAME))
const SHIMS = joinpath(@__DIR__, "../element_viewer/src/shims")
include(joinpath(SHIMS, "fonts.jl"))
include(joinpath(SHIMS, "sysinfo.jl"))
include(joinpath(SOURCE, "view.jl"))
const Demo = NAME == "flux" ? Pack : Survey

struct Browser
    app::Demo
    ui::UIContext
    metrics::AppMetrics
    list::DrawList
    gpu::GpuExportBuffer
end

reserve(n::Int32) = WasmTarget.linear_mem_ensure!(n)
function start(n::Int32)
    ui = UIContext(atlas_from_linear(n), InputState())
    Browser(Demo(), ui, AppMetrics(), DrawList(65536), GpuExportBuffer())
end

function frame(b::Browser, dt::Float32, x::Float32, y::Float32, flags::Int32, key::Int32)
    input = b.ui.input
    input.mouse_x = x
    input.mouse_y = y
    input.mouse_down = (flags & 1) != 0
    input.mouse_clicked = (flags & 2) != 0
    input.last_key = key
    advance!(b.app, input, dt, 1320f0, 820f0)
    render!(b.list, b.app, b.ui, 1320f0, 820f0, b.metrics)
    n = gpu_export_frame!(b.gpu, b.list, b.ui.atlas, Int32(1320), Int32(820),
                          Int32(1320), Int32(820), rgba(6,11,19), true)
    gpu_validate_buffer(b.gpu.bytes, Int(n)) || return Int32(0)
    reserve(n)
    WasmTarget.linear_mem_copy_u8!(Int32(0), b.gpu.bytes, n)
    return n
end

function atlas_pixels(b::Browser)
    data = gpu_atlas_pixels(b.ui.atlas)
    n = Int32(length(data))
    reserve(n)
    WasmTarget.linear_mem_copy_u8!(Int32(0), data, n)
    return n
end
function texture(b::Browser)
    data = b.list.textures[1].pixels
    n = Int32(length(data))
    reserve(Int32(4)*n)
    for i in Int32(1):n
        WasmTarget.linear_mem_store_i32!(Int32(4)*i - Int32(4), reinterpret(Int32, data[i]))
    end
    return n
end
version(b::Browser) = Int32(b.list.textures[1].version)
selected(b::Browser) = Int32(b.app.selected)
mkpath(OUT)
write(joinpath(OUT, "atlas.bin"), encode_glass_atlas(bake_glass_atlas(SOURCE)))
for (name, kind) in (("vert", GPU_SHADER_MAIN_VERT), ("frag", GPU_SHADER_MAIN_FRAG),
                     ("kawaseVert", GPU_SHADER_KAWASE_VERT), ("kawaseFrag", GPU_SHADER_KAWASE_FRAG))
    write(joinpath(OUT, name*".glsl"), gpu_shader_source(kind, GPU_SHADER_ES300))
end
const E = WasmTarget.Entry
entries = [E(reserve, (Int32,)), E(start, (Int32,)), E(atlas_pixels, (Browser,)),
           E(frame, (Browser, Float32, Float32, Float32, Int32, Int32)), E(texture, (Browser,)), E(version, (Browser,)), E(selected, (Browser,))]
bytes = WasmTarget.compile(entries; config=WasmTarget.Config(optimize=true, opt_level=:O2))
write(joinpath(OUT, "app.wasm"), bytes)
println("Compiled ", length(bytes), " bytes")
end
