include("publish.jl")
function tables()
    io = IOBuffer()
    println(io, "const tables = [")
    for palette in (CMAP_VIRIDIS, CMAP_INFERNO, CMAP_PLASMA, CMAP_GRAYSCALE)
        print(io, "new Uint8Array([")
        for i in 0:1024
            c = colormap_sample(palette, i / 1024f0)
            print(io, Int(color_r(c)), ",", Int(color_g(c)), ",", Int(color_b(c)), ",255,")
        end
        println(io, "]),")
    end
    println(io, "];")
    return String(take!(io))
end
publish(page="scalar.html", host="scalar.mjs", file_name="scalar.html", data=tables(), scalar=true)
