#version 300 es
precision highp float;
precision highp int;
precision highp sampler2D;
in vec2 vUV;
uniform sampler2D uSrc;
uniform vec2 uHalfPixel;
uniform float uOffset;
uniform int uPassDir;
out vec4 FragColor;

void main() {
    vec2 uv = vUV;
    vec2 hp = uHalfPixel * uOffset;
    vec4 sum;
    if (uPassDir == 0) {
        sum  = texture(uSrc, uv) * 4.0;
        sum += texture(uSrc, uv - hp);
        sum += texture(uSrc, uv + hp);
        sum += texture(uSrc, uv + vec2(hp.x, -hp.y));
        sum += texture(uSrc, uv - vec2(hp.x, -hp.y));
        sum *= (1.0 / 8.0);
    } else {
        sum  = texture(uSrc, uv + vec2(-hp.x * 2.0, 0.0));
        sum += texture(uSrc, uv + vec2(-hp.x, hp.y)) * 2.0;
        sum += texture(uSrc, uv + vec2(0.0, hp.y * 2.0));
        sum += texture(uSrc, uv + vec2(hp.x, hp.y)) * 2.0;
        sum += texture(uSrc, uv + vec2(hp.x * 2.0, 0.0));
        sum += texture(uSrc, uv + vec2(hp.x, -hp.y)) * 2.0;
        sum += texture(uSrc, uv + vec2(0.0, -hp.y * 2.0));
        sum += texture(uSrc, uv + vec2(-hp.x, -hp.y)) * 2.0;
        sum *= (1.0 / 12.0);
    }
    FragColor = vec4(sum.rgb, 1.0);
}
