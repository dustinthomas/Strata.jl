#version 300 es
precision highp float;
precision highp int;
in vec2 uv;
uniform highp sampler2D field;
uniform highp sampler2D colors;
uniform vec2 bounds;
uniform vec4 missingColor;
out vec4 outputColor;
void main() {
    ivec2 size = textureSize(field, 0);
    ivec2 cell = ivec2(gl_FragCoord.xy);
    float v = texelFetch(field, ivec2(cell.x, size.y - 1 - cell.y), 0).r;
    if (isnan(v) || isinf(v)) {
        outputColor = missingColor;
        return;
    }
    float t;
    if (v < bounds.x) t = 0.;
    else if (v > bounds.y) t = 1.;
    else if (bounds.x == bounds.y) t = .5;
    else {
        // Keep both the span and its reciprocal in normal range.
        float k = bounds.x < -1.0e35 || bounds.y > 1.0e35 ? 0.00390625 : 1.;
        t = (v*k - bounds.x*k) / (bounds.y*k - bounds.x*k);
    }
    int index = int(roundEven(clamp(t, 0., 1.) * 1024.));
    outputColor = texelFetch(colors, ivec2(index, 0), 0);
}
