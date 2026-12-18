using Strata
include("../gpu_fields/grid.jl")
include("../gpu_fields/palette.jl")
using .ScalarFields,.FieldColors
const NX=276
const NY=108
const names=("A1","A2","A3","A4","A5","A6","B1","B2","B3","B4","B5","B6","C1","C2","C3","C4","C5","C6")
const maps=(CMAP_INFERNO,CMAP_VIRIDIS,CMAP_PLASMA)
const palettes=("Inferno","Viridis","Plasma")
mutable struct Pack
    a::Matrix{Float32}
    b::Matrix{Float32}
    source::Matrix{Float32}
    image::FieldImage
    temps::Vector{Float32}
    hist::Matrix{Float32}
    cursor::Int
    tick::Int
    load::Int
    fan::Int
    selected::Int
    fault::Int
    palette::Int
    drag::Int
    running::Bool
    fast::Bool
    carry::Float32
    peak::Float32
    avg::Float32
end
@inline cell(i,j)=1+div(i-1,46)+6*div(NY-j,36)
function Pack()
    a=fill(22f0,NX,NY)
    grid=GridSnapshot(GridAxis(0,1,NX,"mm"),GridAxis(0,1,NY,"mm"),"C",a)
    im=FieldImage(grid,Scale(maps[1],22,82))
    heat=similar(a)
    for j in 1:NY,i in 1:NX
        u=(mod(i-1,46)-22.5f0)/19f0
        v=(mod(j-1,36)-17.5f0)/15f0
        k=cell(i,j)
        heat[i,j]=(0.18f0+0.87f0*exp(-1.55f0*(u*u+v*v)))*(0.8f0+0.16f0*i/NX+0.22f0*sin(7.43f0*k)^2)
    end
    p=Pack(a,similar(a),heat,im,zeros(Float32,18),zeros(Float32,20,240),0,0,78,54,10,0,1,0,true,false,0,0,0)
    reset_pack!(p)
    return p
end
function solve!(p)
    p.tick+=1
    power=0.74f0*(p.load/100f0)^2*(1f0+0.20f0*sin(p.tick*0.027f0))
    loss=0.0035f0+0.013f0*(p.fan/100f0)
    peak=0f0; total=0f0
    fill!(p.temps,0f0)
    @inbounds for j in 1:NY, i in 1:NX
        t=p.a[i,j];k=cell(i,j)
        lap=p.a[max(1,i-1),j]+p.a[min(NX,i+1),j]+p.a[i,max(1,j-1)]+p.a[i,min(NY,j+1)]-4f0*t
        q=power*p.source[i,j]*(k==p.fault ? 2.65f0 : 1f0)
        v=t+0.19f0*lap+q-loss*(t-22f0)
        p.b[i,j]=v
        peak=max(peak,v);total+=v
        p.temps[k]=max(p.temps[k],v)
    end
    p.a,p.b=p.b,p.a
    p.peak=peak;p.avg=total/(NX*NY)
    if iseven(p.tick)
        p.cursor=mod1(p.cursor+1,240)
        for k in 1:18
            p.hist[k,p.cursor]=p.temps[k]
        end
        p.hist[19,p.cursor]=peak;p.hist[20,p.cursor]=p.avg
    end
end
function sync!(p)
    publish_grid!(p.image.source,p.a)
    refresh!(p.image,p.image.source,Scale(maps[p.palette],22,82))
end
function reset_pack!(p)
    fill!(p.a,22f0)
    p.load=78;p.fan=54;p.selected=10;p.fault=0;p.drag=0;p.tick=-480;p.cursor=0;p.palette=1
    p.running=true;p.fast=false;p.carry=0
    for _ in 1:480
        solve!(p)
    end
    sync!(p)
end
@inline function inside(x,y,l,t,w,h)
    l<=x<l+w && t<=y<t+h
end
function advance!(p::Pack,input::InputState,dt::Float32,w::Float32,h::Float32)
    s=min(w/1320f0,h/820f0)
    s>0 || return
    x=(input.mouse_x-(w-1320s)/2)/s;y=(input.mouse_y-(h-820s)/2)/s
    c=input.mouse_clicked;key=input.last_key
    if key==114 || (c && inside(x,y,1194,23,102,40))
        reset_pack!(p);return
    end
    if key==32 || (c && inside(x,y,995,23,115,40))
        p.running=!p.running
    end
    if key==115 || (c && inside(x,y,1118,23,68,40))
        p.fast=!p.fast
    end
    if c && inside(x,y,48,160,828,324)
        p.selected=1+floor(Int,(x-48)/138)+6*floor(Int,(y-160)/108)
    end
    if key==KEY_LEFT || key==KEY_RIGHT || key==KEY_UP || key==KEY_DOWN
        p.selected=clamp(p.selected+(key==KEY_LEFT ? -1 : key==KEY_RIGHT ? 1 : key==KEY_UP ? -6 : 6),1,18)
    end
    if c && inside(x,y,739,105,137,42)
        p.palette=mod1(p.palette+1,3)
        refresh!(p.image,p.image.source,Scale(maps[p.palette],22,82))
    end
    if c && inside(x,y,946,392,324,50)
        p.fault=p.fault==0 ? p.selected : 0
    end
    if c && inside(x,y,946,451,324,46)
        p.load=28;p.fan=100
    end
    if c
        p.drag=inside(x,y,940,201,336,40) ? 1 : inside(x,y,940,297,336,40) ? 2 : 0
    end
    if p.drag>0
        v=clamp(round(Int,(x-950)/316*100),0,100)
        if p.drag==1
            p.load=v
        else
            p.fan=v
        end
    end
    input.mouse_down || (p.drag=0)
    if p.running
        p.carry+=min(0.12f0,dt)*(p.fast ? 60f0 : 20f0)
        n=floor(Int,p.carry)
        p.carry-=n
        for _ in 1:n
            solve!(p)
        end
        n>0 && sync!(p)
    end
    return nothing
end
