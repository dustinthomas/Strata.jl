#version 300 es
precision highp float;
in vec2 uv;
uniform highp sampler2D field;
uniform float tick;
out vec4 outputColor;
void main() {
    float displacement = texture(field, uv).r;
    float v = clamp(0.5 + 0.5 * tick * displacement, 0., 1.);
    vec3 neutral = vec3(0.08, 0.115, 0.19);
    vec3 extreme = v < 0.5 ? vec3(0.1, 0.82, 1.0) : vec3(1., 0.58, 0.17);
    outputColor = vec4(mix(neutral, extreme, abs(2. * v - 1.)), 1.);
}
