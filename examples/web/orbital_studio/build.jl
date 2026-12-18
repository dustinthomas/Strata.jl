module StudioWeb
using Strata
import WasmTarget

const OUT = normpath(joinpath(@__DIR__, "../../../build/web/orbital_studio"))
const SOURCE = normpath(joinpath(@__DIR__, "../../orbital_studio"))
const SHIMS = joinpath(@__DIR__, "../element_viewer/src/shims")
include(joinpath(SHIMS, "fonts.jl"))
include(joinpath(SHIMS, "sysinfo.jl"))
include(joinpath(SOURCE, "studio.jl"))

struct Browser
    app::StudioApp
    ui::UIContext
    metrics::AppMetrics
    list::DrawList
    gpu::GpuExportBuffer
end

reserve(n::Int32) = WasmTarget.linear_mem_ensure!(n)
function start(n::Int32)
    ui = UIContext(atlas_from_linear(n), InputState())
    Browser(StudioApp(1, "WEBGL 2"), ui, AppMetrics(), DrawList(65536), GpuExportBuffer())
end

function frame(b::Browser, dt::Float32, x::Float32, y::Float32, flags::Int32, key::Int32)
    input = b.ui.input
    input.mouse_x = x
    input.mouse_y = y
    input.mouse_down = (flags & 1) != 0
    input.mouse_clicked = (flags & 2) != 0
    input.last_key = key
    step_studio!(b.app, input, dt, 1680f0, 1020f0)
    build_studio_frame!(b.list, b.app, b.ui, 1680f0, 1020f0, b.metrics)
    n = gpu_export_frame!(b.gpu, b.list, b.ui.atlas, Int32(1680), Int32(1020),
                          Int32(1680), Int32(1020), rgba(6,11,19), true)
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
view_id(b::Browser) = Int32(b.app.view)
mkpath(OUT)
write(joinpath(OUT, "atlas.bin"), encode_glass_atlas(bake_glass_atlas(SOURCE)))
for (name, kind) in (("vert", GPU_SHADER_MAIN_VERT), ("frag", GPU_SHADER_MAIN_FRAG),
                     ("kawaseVert", GPU_SHADER_KAWASE_VERT), ("kawaseFrag", GPU_SHADER_KAWASE_FRAG))
    write(joinpath(OUT, name*".glsl"), gpu_shader_source(kind, GPU_SHADER_ES300))
end
const E = WasmTarget.Entry
entries = [E(reserve, (Int32,)), E(start, (Int32,)), E(atlas_pixels, (Browser,)),
           E(frame, (Browser, Float32, Float32, Float32, Int32, Int32)), E(view_id, (Browser,))]
bytes = WasmTarget.compile(entries; config=WasmTarget.Config(optimize=true, opt_level=:O2))
write(joinpath(OUT, "studio.wasm"), bytes)
println("Compiled ", length(bytes), " bytes")
end
