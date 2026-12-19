# Run from the repository root with --project=examples/web/element_viewer.
# Compare native pixels against an actual WasmGC instance using the web codec.
using Strata
using ElementViewerWeb
import WasmTarget

function sample_pixels(atlas::SDFFontAtlas)
    fb = Framebuffer(448, 120)
    list = DrawList(256)
    clear!(fb, rgba(17, 24, 39))
    for row in 0:2
        draw_sdf_text!(list, atlas, 9f0, 6f0 + 36f0 * row, "Café • 24 °C ± 2 µm → Ω",
                       20f0, rgba(237, 243, 255); mono = row == 1, bold = row == 2)
    end
    execute!(fb, list, atlas)
    return fb.pixels
end

function probe(n::Int32)::Int32
    atlas = ElementViewerWeb.atlas_from_linear(n)
    # Exercise the web fallback on a codepoint outside the baked Latin set.
    ensure_glyph!(atlas, UInt32(0x10ffff)) == ensure_glyph!(atlas, UInt32(0x25a1)) ||
        return Int32(-1)
    pixels = sample_pixels(atlas)
    @inbounds for i in eachindex(pixels)
        WasmTarget.linear_mem_store_i32!(Int32(4 * (i - 1)), reinterpret(Int32, pixels[i]))
    end
    return Int32(length(pixels) * 4)
end

out = get(ENV, "EV_WEB_OUT", normpath(joinpath(@__DIR__, "../../../../build/web/element_viewer")))
mkpath(out)
reference = sample_pixels(load_sdf_font(default_system_font_path(); use_cache = false))
@assert any(!=(first(reference)), reference)
write(joinpath(out, "reference.argb"), htol.(reference))
ElementViewerWeb.write_glass_atlas_bin(joinpath(out, "probe.bin"))
entries = [WasmTarget.Entry(ElementViewerWeb.web_reserve, (Int32,)), WasmTarget.Entry(probe, (Int32,))]
write(joinpath(out, "probe.wasm"), WasmTarget.compile(entries; config = WasmTarget.Config(optimize = true, opt_level = :O2)))
run(`node $(joinpath(@__DIR__, "atlas_runtime.mjs")) $out`)
