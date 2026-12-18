using Strata

const REGIONS = ("Meridian Rift", "Caldera Bank", "Twin Shoals")
const ROUTES = ("Eastbound", "Switchback", "Ring survey")
const STYLES = ("Ocean", "Mineral", "Twilight")
const MAP_W = 600
const MAP_H = 288

const STATIONS = ("Station A", "Station B", "Station C", "Station D")
struct Station
    area::Int
    x::Float32
    y::Float32
end

mutable struct Survey
    relief::Vector{Float32}
    texture::Texture2D
    selected::Int
    route::Int
    style::Int
    width::Int
    speed::Int
    running::Bool
    grid::Bool
    contours::Bool
    track::Bool
    beam::Bool
    pinned::Bool
    t::Float32
    x::Float32
    y::Float32
    marks::Vector{Station}
end

function Survey()
    a = Survey(zeros(Float32, MAP_W*MAP_H), Texture2D(MAP_W, MAP_H),
               1, 2, 1, 2, 1, true, true, true, true, true, false, 0.31f0, 0.5f0, 0.5f0, fill(Station(0,0f0,0f0),4))
    rebuild!(a)
    return a
end

@inline function depth(region, u, v)
    x = (u-0.5f0)*2.08f0
    y = v-0.5f0
    a = sin(8f0*x + 3f0*y)
    b = sin(13f0*y - 2f0*x)
    ripple = 7f0*a*b + 2.6f0*sin(32f0*x + 18f0*y + a)*cos(23f0*y + 2f0*b)
    if region == 1
        d = x + 0.8f0*y + 0.12f0*sin(9f0*y) + 0.04f0*b
        z = 96f0 + 178f0*exp(-11f0*d*d) - 54f0*cos(5f0*x-2f0*y+0.7f0*b)
    elseif region == 2
        r = sqrt(x*x + 1.2f0*y*y) + 0.025f0*a*b
        z = 215f0 - 180f0*exp(-95f0*(r-0.32f0)^2) + 42f0*cos(6f0*r)
    else
        z = 245f0 - 218f0*exp(-6f0*(x+0.43f0)^2-9f0*(y+0.12f0)^2) -
            191f0*exp(-9f0*(x-0.42f0)^2-11f0*(y-0.12f0)^2)
    end
    return clamp(z+ripple, 10f0, 340f0)
end

function water(style, d, light)
    t = clamp(1f0-d/340f0, 0f0, 1f0)
    if style == 1
        r = 8f0+22f0*t+175f0*t^5
        g = 19f0+209f0*t^1.46f0
        b = 48f0+138f0*sin(2.25f0*t)
    else
        c = colormap_sample(style == 2 ? CMAP_VIRIDIS : CMAP_PLASMA, t)
        r, g, b = Float32(color_r(c)), Float32(color_g(c)), Float32(color_b(c))
    end
    return rgba(round(Int,min(255f0,r*light)),round(Int,min(255f0,g*light)),round(Int,min(255f0,b*light)))
end

function rebuild!(a)
    for j in 1:MAP_H, i in 1:MAP_W
        a.relief[i+(j-1)*MAP_W] = depth(a.selected,(i-0.5f0)/MAP_W,(j-0.5f0)/MAP_H)
    end
    shade!(a)
end

function shade!(a)
    for j in 1:MAP_H, i in 1:MAP_W
        k = i+(j-1)*MAP_W
        d = a.relief[k]
        dx = d-a.relief[i==1 ? k : k-1]
        dy = d-a.relief[j==1 ? k : k-MAP_W]
        light = clamp(1f0-0.064f0*(dx+dy),0.63f0,1.28f0)
        if a.contours && abs(d-25f0*round(d/25f0)) < max(0.36f0,0.35f0*(abs(dx)+abs(dy)))
            light *= 0.68f0
        end
        a.texture.pixels[k] = water(a.style,d,light).argb
    end
    texture_mark_dirty!(a.texture)
    return nothing
end

@inline function route_position(route, t)
    if route == 1
        return 0.06f0+0.88f0*t, 0.72f0-0.45f0*t
    elseif route == 2
        return 0.06f0+0.88f0*t, 0.5f0+0.28f0*sin(12.566371f0*t)
    end
    return 0.5f0+0.32f0*cos(6.283185f0*t), 0.5f0+0.36f0*sin(6.283185f0*t)
end

function advance!(a::Survey, input::InputState, dt::Float32, w::Float32, h::Float32)
    if a.running
        a.t += min(dt,0.1f0)*a.speed/55f0
        a.t -= floor(a.t)
    end
    return nothing
end
