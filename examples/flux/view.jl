include("model.jl")
include("../science/drawing.jl")

function topbar(v,p)
    box(v,0,0,1320,84,rgba(13,21,30),0)
    ln(v,0,84,1320,84,EDGE)
    for i in 0:2
        ln(v,28+i*10,53-i*3,39+i*10,31-i*3,ICE,5)
    end
    txt(v,80,42,"FLUX",25,INK,true)
    ln(v,176,27,176,57,EDGE)
    txt(v,196,42,"Battery thermal lab",21,INK,true)
    txt(v,454,42,"STRATA   /   SIMULATION",13,MUT,false,true)
    dot(v,812,42,4,p.running ? ICE : GOLD)
    txt(v,825,42,p.running ? "LIVE" : "HELD",13,p.running ? ICE : GOLD,true)
    num(v,889,42,p.tick÷20,17,INK,"s")
    btn(v,995,23,115,40,p.running ? "Pause" : "Run",ICE,p.running ? ICON_PAUSE : ICON_PLAY)
    btn(v,1118,23,68,40,p.fast ? "3×" : "1×",GOLD)
    btn(v,1194,23,102,40,"Reset",INK,ICON_RESET)
end
function field(v,p)
    card(v,24,100,876,446)
    txt(v,48,129,"Pack temperature",20,INK,true)
    txt(v,275,129,"18 CELLS   /   276 × 108",13,MUT,false,true)
    btn(v,739,111,137,34,palettes[p.palette],INK,ICON_REFRESH)
    box(v,43,155,838,334,BG,9)
    draw!(v.l,Rect(X(v,48),Y(v,160),828v.s,324v.s),p.image.texture)
    for k in 1:18
        x=48+138mod(k-1,6);y=160+108div(k-1,6)
        rim(v,x,y,138,108,BG,6,6)
        yes=p.selected==k;fault=p.fault==k
        accent=fault ? HOT : ICE
        if yes || fault || hover(v,x,y,138,108)
            rim(v,x+4,y+4,130,100,yes||fault ? accent : INK,7,2)
        end
        box(v,x+10,y+10,35,22,yes||fault ? accent : rgba(9,15,26,195),5)
        txt(v,x+18,y+21,names[k],14,yes||fault ? BG : INK,true)
        box(v,x+38,y+40,62,29,rgba(9,10,20,182),7)
        num(v,x+46,y+55,p.temps[k],17,INK,"°C")
        if fault
            ic(v,ICON_WARNING,x+104,y+11,21,INK)
        end
    end
    txt(v,48,515,"22°C",14,MUT,true)
    for i in 0:159
        box(v,98+3i,510,3.3f0,10,colormap_sample(maps[p.palette],i/159f0),0)
    end
    txt(v,590,515,"82°C+",14,MUT,true)
    ic(v,ICON_PIN,693,505,19,ICE)
    txt(v,720,515,"Select a cell to probe",14,MUT)
end
function slider(v,y,str,value,c)
    txt(v,946,y,str,17,INK,true)
    num(v,1205,y,value,20,c,"%")
    x=950+316value/100f0
    box(v,950,y+34,316,7,EDGE,3)
    box(v,950,y+34,x-950,7,c,3)
    dot(v,x,y+37,hover(v,940,y+17,336,40) ? 15 : 11,with_alpha(c,0x42))
    dot(v,x,y+37,8,c);dot(v,x,y+37,3,BG)
    txt(v,948,y+62,"0",12,MUT);txt(v,1242,y+62,"100",12,MUT)
end
function controls(v,p)
    card(v,920,100,376,446)
    txt(v,946,129,"Test conditions",20,INK,true)
    ic(v,ICON_SETTINGS,1245,118,22,MUT)
    ln(v,946,154,1270,154,EDGE)
    slider(v,184,"Electrical load",p.load,HOT)
    slider(v,280,"Cooling fan",p.fan,ICE)
    ln(v,946,363,1270,363,EDGE)
    fault=p.fault!=0
    col=fault ? GOLD : HOT
    box(v,946,392,324,50,with_alpha(col,hover(v,946,392,324,50) ? 0x45 : 0x18))
    rim(v,946,392,324,50,with_alpha(col,0x88))
    ic(v,ICON_WARNING,964,406,22,col)
    txt(v,1000,417,fault ? "Clear fault" : "Inject fault",17,col,true)
    txt(v,1227,417,names[fault ? p.fault : p.selected],16,col,true,true)
    btn(v,946,451,324,46,"Cool down",ICE,ICON_PUMP)
    txt(v,946,520,"Reduces load to 28% and sets fan to 100%.",14,MUT)
end
function chart(v,p)
    card(v,24,562,876,234)
    txt(v,48,594,"Thermal history",19,INK,true)
    txt(v,246,594,"24 s",14,MUT)
    for (x,label,c) in ((465,"Cell",ICE),(580,"Hottest",HOT),(727,"Average",BLUE))
        dot(v,x,594,4,c);txt(v,x+12,594,label,14,MUT)
    end
    txt(v,518,594,names[p.selected],14,ICE,true)
    hi=100
    for i in 1:240
        hi=max(hi,40ceil(Int,(p.hist[19,i]-20)/40)+20)
    end
    for i in 0:4
        y=752-31i
        ln(v,90,y,873,y,EDGE)
        num(v,45,y,20+(hi-20)*i÷4,12,MUT)
    end
    for i in 0:4
        x=90+195i
        ln(v,x,628,x,752,EDGE)
        txt(v,x-10,774,("-24 s","-18 s","-12 s","-6 s","Now")[i+1],12,MUT)
    end
    for (k,c) in ((19,HOT),(20,BLUE),(p.selected,ICE))
        old=0f0
        for i in 1:240
            x=90f0+783f0*(i-1)/239
            y=752f0-124f0*(p.hist[k,mod1(p.cursor+i,240)]-20f0)/(hi-20)
            i>1 && ln(v,x-783f0/239,old,x,y,c,k==p.selected ? 2.6f0 : 1.8f0)
            old=y
        end
        dot(v,873,old,4,c)
    end
    card(v,920,562,376,234)
    txt(v,946,594,"Cell probe",19,INK,true)
    box(v,1068,580,46,28,rgba(26,65,66),6)
    txt(v,1080,594,names[p.selected],16,ICE,true)
    val=p.temps[p.selected]
    col=val>=70 ? HOT : ICE
    num(v,946,650,val,49,col,"°C")
    txt(v,1130,642,val>=70 ? "High heat" : "Tracking",16,col,true)
    txt(v,1130,665,"Cell maximum",14,MUT)
    ln(v,946,696,1270,696,EDGE)
    txt(v,946,725,"PACK PEAK",13,MUT,false,true)
    txt(v,1121,725,"PACK MEAN",13,MUT,false,true)
    num(v,946,761,p.peak,26,HOT,"°C")
    num(v,1121,761,p.avg,26,BLUE,"°C")
end
function render!(l::DrawList,p::Pack,ui::UIContext,w::Float32,h::Float32,metrics::AppMetrics)
    reset!(l)
    s=min(w/1320f0,h/820f0)
    s>0 || return nothing
    ox=(w-1320s)/2;oy=(h-820s)/2
    v=View(l,ui.atlas,s,ox,oy,(ui.input.mouse_x-ox)/s,(ui.input.mouse_y-oy)/s)
    box(v,0,0,1320,820,BG,0)
    topbar(v,p);field(v,p);controls(v,p);chart(v,p)
    nothing
end
