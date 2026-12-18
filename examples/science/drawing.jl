const BG=rgba(8,14,21)
const PANEL=rgba(17,26,37)
const EDGE=rgba(43,57,72)
const INK=rgba(237,243,249)
const MUT=rgba(155,174,194)
const ICE=rgba(80,229,203)
const HOT=rgba(255,141,91)
const GOLD=rgba(255,209,108)
const BLUE=rgba(133,171,255)
struct View
    l::DrawList
    a::SDFFontAtlas
    s::Float32
    ox::Float32
    oy::Float32
    mx::Float32
    my::Float32
end
X(v,x)=v.ox+v.s*x
Y(v,y)=v.oy+v.s*y
rr(v,x,y,w,h,r)=RoundedRect(X(v,x),Y(v,y),w*v.s,h*v.s,r*v.s)
box(v,x,y,w,h,c,r=8)=draw!(v.l,rr(v,x,y,w,h,r),Fill(c))
rim(v,x,y,w,h,c,r=8,d=1)=draw!(v.l,rr(v,x,y,w,h,r),Stroke(c,d*v.s))
dot(v,x,y,r,c)=draw!(v.l,Circle(X(v,x),Y(v,y),r*v.s),Fill(c))
ln(v,x,y,u,z,c,d=1)=draw!(v.l,Line(X(v,x),Y(v,y),X(v,u),Y(v,z)),Stroke(c,d*v.s))
ic(v,i,x,y,d,c)=draw_icon!(v.l,i,X(v,x),Y(v,y),d*v.s,c)
hover(v,x,y,w,h)=x<=v.mx<x+w && y<=v.my<y+h
function txt(v,x,y,str,size=16,c=INK,bold=false,mono=false)
    fs=size*v.s
    top=text_top_at_baseline(v.a,text_baseline_at_center(v.a,Y(v,y),fs;mono,bold),fs)
    draw_sdf_text!(v.l,v.a,X(v,x),top,str,fs,c;mono,bold)
end
function num(v,x,y,n,size,c=INK,unit="")
    fs=size*v.s
    top=text_top_at_baseline(v.a,text_baseline_at_center(v.a,Y(v,y),fs),fs)
    next=draw_sdf_int!(v.l,v.a,X(v,x),top,Int32(round(Int,n)),fs,c)
    !isempty(unit) && txt(v,(next-v.ox)/v.s+4,y,unit,size*0.72f0,c)
end
function card(v,x,y,w,h)
    draw!(v.l,rr(v,x,y,w,h,15),GradientFill(rgba(20,30,43),rgba(14,22,33),1.57f0,true))
    rim(v,x,y,w,h,EDGE,15)
end
function btn(v,x,y,w,h,str,c=INK,icon=ICON_NONE)
    over=hover(v,x,y,w,h)
    box(v,x,y,w,h,over ? rgba(49,67,84) : rgba(30,43,58),8)
    rim(v,x,y,w,h,over ? c : rgba(55,72,91))
    if icon!=ICON_NONE
        ic(v,icon,x+12,y+(h-18)/2f0,18,c)
    end
    txt(v,x+(icon==ICON_NONE ? 14 : 38),y+h/2f0,str,15,c,true)
end
