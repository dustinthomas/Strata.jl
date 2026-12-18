function heat_step!(next, current)
    w, h = size(current)
    @inbounds for y in 2:h-1, x in 2:w-1
        center = current[x, y]
        neighbors = current[x-1, y] + current[x+1, y] + current[x, y-1] + current[x, y+1]
        next[x, y] = center + 0.2f0 * (neighbors - 4f0 * center)
    end
    return nothing
end

function plate(w, h)
    x, y = GridAxis(0, 1, w, "mm"), GridAxis(0, 1, h, "mm")
    a = fill(293f0, w, h)
    a[1, :] .= 373f0
    return x, y, a, copy(a)
end
