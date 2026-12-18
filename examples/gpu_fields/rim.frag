#version 300 es
precision highp float;
in vec2 uv;
uniform float tick;
out vec4 outputColor;

// Coordinates in viewport heights. The probe always uses a 2:1 field.
void main() {
    vec2 q = (uv - vec2(.42, .5)) * vec2(2., 1.) / .31;
    float radius = length(q);
    float sun = max(0., -.57*q.x - .62*q.y + .54*sqrt(max(0.,1.-dot(q,q))));
    float limb = exp(-abs(radius - 1.) * (radius < 1. ? 28. : 19.));
    vec3 tint = vec3(73.,174.,255.);
    vec3 rgb;
    if (radius < 1.) {
        rgb = vec3(7.,15.,34.) + tint * (.72*sun + limb*(.34 + .52*sun));
    } else {
        float distanceY = abs(uv.y - (.5 + tick - .44*(uv.x - .42)));
        float route = .32*exp(-distanceY*62.) + .68*max(0.,1.-distanceY*265.);
        rgb = mix(vec3(6.,13.,27.) + route*vec3(202.,177.,101.), tint, .48*limb);
    }
    outputColor = vec4(rgb / 255., 1.);
}
