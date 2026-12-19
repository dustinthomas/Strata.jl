module MeridianWeb
using Strata
import WasmTarget

const OUT = normpath(joinpath(@__DIR__, "../../../build/web/meridian"))
const SOURCE = normpath(joinpath(@__DIR__, "../../meridian"))
const SHIMS = joinpath(@__DIR__, "../element_viewer/src/shims")
include(joinpath(SHIMS, "fonts.jl"))
include(joinpath(SHIMS, "sysinfo.jl"))
include(joinpath(SOURCE, "dashboard.jl"))

include("../viewport.jl")

mutable struct Browser
    app::Meridian
    ui::UIContext
    metrics::AppMetrics
    list::DrawList
    gpu::GpuExportBuffer
    width::Int32
    height::Int32
    drawable_w::Int32
    drawable_h::Int32
end

reserve(n::Int32) = WasmTarget.linear_mem_ensure!(n)
function start(n::Int32)
    ui = UIContext(atlas_from_linear(n), InputState())
    Browser(Meridian(), ui, AppMetrics(), DrawList(65536), GpuExportBuffer(),
            Int32(1440), Int32(900), Int32(1440), Int32(900))
end

function web_resize(b::Browser, w::Int32, h::Int32, dpr::Float32)::Int32
    (_css_ok(w) && _css_ok(h)) || return Int32(0)
    scale = _dpr_use(dpr)
    dw = _phys_edge(w, scale)
    dh = _phys_edge(h, scale)
    (dw > 0 && dh > 0) || return Int32(0)
    # Retain a usable toolbar on very narrow screens.
    b.width = max(w, Int32(360))
    b.height = max(h, Int32(320))
    b.drawable_w = dw
    b.drawable_h = dh
    b.ui.input.dpi_scale = b.metrics.dpi_scale = Float32(dw) / Float32(b.width)
    return _pack_phys(dw, dh)
end

function frame(b::Browser, wheel::Float32, x::Float32, y::Float32, flags::Int32, key::Int32)
    input = b.ui.input
    input.mouse_x = x
    input.mouse_y = y
    input.mouse_down = (flags & 1) != 0
    input.mouse_clicked = (flags & 2) != 0
    input.last_key = key
    input.key_mod = (flags & 4) != 0 ? MOD_SHIFT : MOD_NONE
    input.wheel_y = wheel
    build_meridian!(b.list, b.app, b.ui, Float32(b.width), Float32(b.height), b.metrics)
    n = gpu_export_frame!(b.gpu, b.list, b.ui.atlas, b.width, b.height,
                          b.drawable_w, b.drawable_h, b.ui.theme.bg, true)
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
site(b::Browser) = Int32(b.app.site)
day(b::Browser) = Int32(b.app.day)
dark(b::Browser) = Int32(b.app.dark)
forecast(b::Browser) = Int32(b.app.forecast)
density(b::Browser) = Int32(b.app.density)
mkpath(OUT)
write(joinpath(OUT, "atlas.bin"), encode_glass_atlas(bake_glass_atlas(SOURCE)))
for (name, kind) in (("vert", GPU_SHADER_MAIN_VERT), ("frag", GPU_SHADER_MAIN_FRAG),
                     ("kawaseVert", GPU_SHADER_KAWASE_VERT), ("kawaseFrag", GPU_SHADER_KAWASE_FRAG))
    write(joinpath(OUT, name*".glsl"), gpu_shader_source(kind, GPU_SHADER_ES300))
end
const E = WasmTarget.Entry
entries = [E(reserve, (Int32,)), E(start, (Int32,)), E(atlas_pixels, (Browser,)),
           E(web_resize, (Browser, Int32, Int32, Float32)),
           E(frame, (Browser, Float32, Float32, Float32, Int32, Int32)), E(site, (Browser,)),
           E(day, (Browser,)), E(dark, (Browser,)), E(forecast, (Browser,)), E(density, (Browser,))]
bytes = WasmTarget.compile(entries; config=WasmTarget.Config(optimize=true, opt_level=:O2))
write(joinpath(OUT, "meridian.wasm"), bytes)
println("Compiled ", length(bytes), " bytes")
end
