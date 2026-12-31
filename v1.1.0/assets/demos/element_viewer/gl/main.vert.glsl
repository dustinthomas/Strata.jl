#version 300 es
precision highp float;
precision highp int;
layout (location = 0) in vec2 aPos;
layout (location = 1) in vec2 aUV;
layout (location = 2) in vec4 aColor;
layout (location = 3) in float aMode;

uniform vec2 uViewport;

out vec2 vUV;
out vec2 vPos;
out vec4 vColor;
flat out float vMode;

void main() {
    vec2 ndc = vec2((aPos.x / uViewport.x) * 2.0 - 1.0,
                    1.0 - (aPos.y / uViewport.y) * 2.0);
    gl_Position = vec4(ndc, 0.0, 1.0);
    vUV = aUV;
    vPos = aPos;
    vColor = aColor.bgra;
    vMode = aMode;
}
