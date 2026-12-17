#version 300 es
precision highp float;
in vec2 uv;
out vec4 outputColor;
uniform float tick;
void main(){
 vec2 q=(uv-vec2(.32,.50))*vec2(5.,2.5);
 float d=dot(q,q);
 float r=clamp(1.-abs(uv.y-(.60-.32*uv.x))*60.,0.,1.);
 float v=d<1.? .2+.72*max(0.,q.x*sin(tick)-q.y*.4+sqrt(max(0.,1.-d))*cos(tick)):.02+.8*r;
 outputColor=vec4(.4*v,.7*v,v,1.);
}
