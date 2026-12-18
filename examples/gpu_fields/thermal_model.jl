mutable struct ThermalPlate
    image::FieldImage
    probe::Probe
    initial::Matrix{Float32}
    current::Matrix{Float32}
    next::Matrix{Float32}
    playing::Bool
end

function ThermalPlate()
    x, y, hot, work = plate(256, 128)
    # Two deposited hot spots, with a continuously heated left boundary.
    for j in 2:127, i in 2:255
        a = ((i - 84)^2 + (j - 48)^2) / 260f0
        b = ((i - 175)^2 + (j - 78)^2) / 520f0
        hot[i,j] += 76f0 * exp(-a) + 42f0 * exp(-b)
    end
    grid = GridSnapshot(x, y, "K", hot)
    image = FieldImage(grid, Scale(CMAP_INFERNO, 293, 373))
    probe = Probe(grid)
    Inspection.select!(probe, 84, 48)
    return ThermalPlate(image, probe, copy(hot), hot, work, false)
end

title(::ThermalPlate) = "Plate temperature"

function advance!(plate::ThermalPlate)
    for _ in 1:8
        heat_step!(plate.next, plate.current)
        plate.current, plate.next = plate.next, plate.current
    end
    publish_grid!(plate.image.source, plate.current)
end

function restart!(plate::ThermalPlate)
    copyto!(plate.current, plate.initial)
    publish_grid!(plate.image.source, plate.current)
end
