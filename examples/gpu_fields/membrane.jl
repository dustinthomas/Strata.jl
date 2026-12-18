mutable struct Explorer
    image::FieldImage
    probe::Probe
    mode::Matrix{Float32}
    work::Matrix{Float32}
    step::Int
    playing::Bool
end

function membrane_image()
    x = GridAxis(0, 0.01, 512, "m")
    y = GridAxis(0, 0.01, 256, "m")
    samples = Float32[10 * sinpi(3 * (i - 0.5) / x.count) * sinpi(2 * (j - 0.5) / y.count)
                      for i in 1:x.count, j in 1:y.count]
    samples[380:392, 84:96] .= NaN32
    field = GridSnapshot(x, y, "mm", samples)
    probe = Probe(field)
    Inspection.select!(probe, 86, 64) # start near an antinode
    return Explorer(FieldImage(field), probe, samples, similar(samples), 0, false)
end

title(::Explorer) = "Membrane displacement"

function advance!(app::Explorer)
    app.step = mod(app.step + 1, 60)
    amplitude = cospi(Float32(app.step) / 30f0)
    @. app.work = app.mode * amplitude
    publish_grid!(app.image.source, app.work)
end

function restart!(app::Explorer)
    app.step = 0
    publish_grid!(app.image.source, app.mode)
end
