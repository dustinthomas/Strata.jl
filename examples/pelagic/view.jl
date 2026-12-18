include("survey.jl")
include("../science/drawing.jl")
include("menus.jl")

function header(v,a)
    for i in 0:2
        for k in 0:18
            y = 69+10i
            ln(v,30+2k,y+3sin(0.32f0*k),32+2k,y+3sin(0.32f0*(k+1)),ICE,2.8f0)
        end
    end
    txt(v,84,80,"PELAGIC",24,INK,true)
    ln(v,225,65,225,96,EDGE)
    txt(v,251,80,REGIONS[a.selected],22,INK,true)
    txt(v,498,81,"MULTIBEAM SURVEY     /     SIMULATED",13,MUT,false,true)
    dot(v,938,80,4,a.running ? ICE : GOLD)
    txt(v,953,80,a.running ? "SCANNING" : "ON HOLD",14,a.running ? ICE : GOLD,true)
    btn(v,1078,60,114,40,a.running ? "Pause" : "Run",ICE,a.running ? ICON_PAUSE : ICON_PLAY)
    btn(v,1200,60,96,40,("1×","2×","3×")[a.speed],INK,ICON_GAUGE)
end

function vessel(v,x,y,dx,dy)
    # Local coordinates along the hull and its perpendicular.
    for (w,d,col) in ((9,22,rgba(6,26,43)),(7,19,INK))
        for sign in (-1,1)
            draw!(v.l,Triangle(Vec2(X(v,x+d*dx),Y(v,y+d*dy)),
                Vec2(X(v,x-12dx+sign*w*dy),Y(v,y-12dy-sign*w*dx)),
                Vec2(X(v,x-12dx),Y(v,y-12dy))),Fill(col))
        end
    end
    ln(v,x-7dx,y-7dy,x+4dx,y+4dy,BG,5)
    dot(v,x,y,2.2f0,GOLD)
end

function chart!(v,a)
    u,z = route_position(a.route,a.t)
    x,y = 28+900u,126+432z
    un,zn = route_position(a.route,a.t+0.001f0)
    dx,dy = 900*(un-u),432*(zn-z)
    norm = sqrt(dx*dx+dy*dy)
    dx /= norm
    dy /= norm
    draw!(v.l,Rect(X(v,28),Y(v,126),900v.s,432v.s),a.texture)
    set_clip!(v.l,X(v,28),Y(v,126),900v.s,432v.s)
    if a.grid
        for i in 1:9
            ln(v,28+90i,126,28+90i,558,rgba(212,254,255,46))
        end
        for i in 1:4
            ln(v,28,126+86.4f0*i,928,126+86.4f0*i,rgba(212,254,255,46))
        end
    end
    if a.track
        ox,oy = route_position(a.route,0f0)
        for i in 1:240
            nx,ny = route_position(a.route,i/240f0)
            if i <= a.t*240 || mod(i,4)<2
                ln(v,28+900ox,126+432oy,28+900nx,126+432ny,i<=a.t*240 ? GOLD : rgba(231,248,254,198),2)
            end
            ox,oy = nx,ny
        end
    end
    if a.beam
        radius = 28f0+28f0*a.width
        for k in 0:34
            q = k/34f0
            f = radius*q
            ln(v,x-20dx*q-dy*f,y-20dy*q+dx*f,x-20dx*q+dy*f,y-20dy*q-dx*f,rgba(111,255,225,42),2)
        end
        for k in 0:2
            phase = a.t*55f0*0.52f0+k/3f0
            f = phase-floor(phase)
            draw!(v.l,Circle(X(v,x),Y(v,y),radius*f*v.s),Stroke(rgba(210,255,234,round(Int,210*(1-f))),2v.s))
        end
    end
    for i in 1:4
        mark = a.marks[i]
        if mark.area == a.selected
            mx, my = 28+900mark.x, 126+432mark.y
            dot(v,mx,my,11,BG)
            txt(v,mx-5,my,("A","B","C","D")[i],14,GOLD,true)
        end
    end
    vessel(v,x,y,dx,dy)
    if a.pinned
        x,y = 28+900a.x,126+432a.y
        ln(v,28,y,928,y,rgba(255,255,255,150))
        ln(v,x,126,x,558,rgba(255,255,255,150))
        dot(v,x,y,8,BG);dot(v,x,y,5,GOLD)
    end
    reset_clip!(v.l)
    box(v,44,142,182,33,rgba(5,16,31,205))
    txt(v,58,159,"01   /   DEPTH MAP",14,INK,true,true)
    box(v,829,142,82,33,rgba(5,16,31,205))
    ic(v,ICON_ARROW_UP,842,150,17,INK)
    txt(v,869,159,"N",15,INK,true)
    box(v,44,506,323,36,rgba(5,16,31,221))
    txt(v,56,524,"10 m",13,INK)
    for i in 0:99
        box(v,104+2i,519,2.5f0,10,water(a.style,10+330i/99f0,1f0),0)
    end
    txt(v,311,524,"340 m",13,INK)
    box(v,753,506,158,36,rgba(5,16,31,221))
    ln(v,767,526,857,526,INK,2)
    ln(v,767,520,767,530,INK,2)
    ln(v,857,520,857,530,INK,2)
    txt(v,866,524,"1 km",12,INK)
end

function station(v,a,u,z)
    card(v,948,126,348,432)
    txt(v,974,161,"Sounding",20,INK,true)
    txt(v,1173,161,a.pinned ? "PINNED" : "VESSEL",14,a.pinned ? GOLD : ICE,true,true)
    ln(v,974,189,1270,189,EDGE)
    d = depth(a.selected,u,z)
    num(v,974,235,d,52,ICE,"m")
    txt(v,975,278,"Depth below surface",16,MUT)
    ln(v,974,305,1270,305,EDGE)
    txt(v,975,335,"Route",16,MUT)
    txt(v,1126,335,ROUTES[a.route],16,INK,true)
    txt(v,975,375,"Beam width",16,MUT)
    txt(v,1126,375,("Narrow","Standard","Wide")[a.width],16,INK,true)
    txt(v,975,415,"Palette",16,MUT)
    txt(v,1126,415,STYLES[a.style],16,INK,true)
    ln(v,974,450,1270,450,EDGE)
    if a.pinned
        btn(v,974,480,294,52,"Follow vessel",ICE,ICON_ROUTE)
    else
        ic(v,ICON_PIN,975,494,22,ICE)
        txt(v,1007,505,"Click the map to pin a probe",15,INK)
    end
end

function profile(v,a,u,z)
    card(v,28,578,1268,218)
    txt(v,51,609,"02   /   SEABED PROFILE",15,INK,true,true)
    txt(v,330,609,"West to east through the sounding",15,MUT)
    txt(v,1060,609,"PASS",13,MUT,true,true)
    num(v,1121,609,100a.t,16,ICE,"%")
    box(v,1181,606,90,6,EDGE,3)
    box(v,1181,606,90a.t,6,ICE,3)
    for i in 0:3
        y=641+42i
        ln(v,100,y,1268,y,EDGE)
        num(v,52,y,i*100,13,MUT,"m")
    end
    oy=0f0
    for i in 0:584
        x=100+2i
        d=depth(a.selected,i/584f0,z)
        y=641+0.42f0*d
        ln(v,x,y,x,784,with_alpha(water(a.style,d,1f0),0x82),2.1f0)
        i>0 && ln(v,x-2,oy,x,y,ICE,2)
        oy=y
    end
    x=100+1168u
    y=641+0.42f0*depth(a.selected,u,z)
    ln(v,x,635,x,784,GOLD,1.5f0)
    dot(v,x,y,7,BG);dot(v,x,y,4,GOLD)
end

function render!(l::DrawList,a::Survey,ui::UIContext,w::Float32,h::Float32,metrics::AppMetrics)
    reset!(l)
    s=min(w/1320f0,h/820f0)
    s>0 || return nothing
    ox=(w-1320s)/2;oy=(h-820s)/2
    v=View(l,ui.atlas,s,ox,oy,(ui.input.mouse_x-ox)/s,(ui.input.mouse_y-oy)/s)
    box(v,0,0,1320,820,BG,0)
    was_open = ui.overlays.menu_bar_open_id != WIDGET_ID_NONE
    begin_frame!(ui,Rect(ox,oy,1320s,820s),0.016f0)
    begin_vstack!(ui; gap=0f0, weight=1f0)
    menus!(ui,a)
    ui_spacer!(ui; weight=1f0)
    end_container!(ui)
    end_base!(ui,l)
    if !was_open && ui.overlays.menu_bar_open_id == WIDGET_ID_NONE
        interact!(v,a,ui.input)
    end
    header(v,a)
    chart!(v,a)
    u,z = a.pinned ? (a.x,a.y) : route_position(a.route,a.t)
    station(v,a,u,z)
    profile(v,a,u,z)
    end_overlays!(ui,l)
    return nothing
end
