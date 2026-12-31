#version 300 es
precision highp float;
precision highp int;
precision highp sampler2D;
in vec2 vUV;
in vec2 vPos;
in vec4 vColor;
flat in float vMode;

uniform sampler2D uAtlas;
uniform sampler2D uR8Atlas;
uniform sampler2D uImage;
uniform sampler2D uSdfParams;
uniform sampler2D uBackdrop;
uniform int uBackdropReady;
uniform int uRClipParam;
out vec4 FragColor;

uint pcgHash(uint v) {
    uint state = v * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

float glassDither(uvec2 p) {
    uint h = pcgHash(p.x + pcgHash(p.y));
    return ((float(h >> 9u) + 0.5) * (1.0 / 8388608.0) - 0.5) * (1.0 / 255.0);
}

float erfcApprox(float x) {
    float t = min(abs(x), 64.0);
    float p = 1.0 + t * (0.278393 + t * (0.230389 + t * (0.000972 + t * 0.078108)));
    float p2 = p * p;
    float inv_p4 = 1.0 / (p2 * p2);
    return x >= 0.0 ? inv_p4 : (2.0 - inv_p4);
}

void main() {
    vec4 outColor;
    if (vMode > 4103.5) {
        int pidx = clamp(int(floor(vMode - 4104.0 + 0.5)), 0, 4095);
        int tx = (pidx & 63) * 3;
        int ty = pidx >> 6;
        vec4 p0 = texelFetch(uSdfParams, ivec2(tx, ty), 0);
        vec4 p1 = texelFetch(uSdfParams, ivec2(tx + 1, ty), 0);
        vec4 p2 = texelFetch(uSdfParams, ivec2(tx + 2, ty), 0);

        vec2 bc = p0.xy;
        vec2 bh = p0.zw;
        float br = p1.x;
        vec2 bq = abs(vPos - bc) - bh + br;
        float bd = length(max(bq, vec2(0.0))) + min(max(bq.x, bq.y), 0.0) - br;
        float bw = max(0.5 * fwidth(bd), 1e-4);
        float bcov = 1.0 - smoothstep(-bw, bw, bd);

        if (uBackdropReady == 0) {
            outColor = vec4(vColor.rgb, p2.x * bcov);
        } else {
            vec2 bsize = max(vec2(textureSize(uBackdrop, 0)), vec2(1.0));
            vec2 buv = clamp(gl_FragCoord.xy / bsize, vec2(0.0), vec2(1.0));
            vec3 col = texture(uBackdrop, buv).rgb;
            float luma = dot(col, vec3(0.2126, 0.7152, 0.0722));
            col = mix(vec3(luma), col, p1.y);
            col = mix(col, vColor.rgb, vColor.a);
            if (p1.z > 0.0) {
                uvec2 gpx = uvec2(floor(max(gl_FragCoord.xy, vec2(0.0))));
                uint gh = pcgHash(gpx.x + pcgHash(gpx.y));
                float gnoise = (float(gh >> 9u) + 0.5) * (1.0 / 8388608.0) - 0.5;
                col += gnoise * p1.z;
            }
            outColor = vec4(clamp(col, 0.0, 1.0), bcov);
        }
    } else if (vMode > 7.5) {
        int pidx = clamp(int(floor(vMode - 8.0 + 0.5)), 0, 4095);
        int tx = (pidx & 63) * 3;
        int ty = pidx >> 6;
        vec4 p0 = texelFetch(uSdfParams, ivec2(tx, ty), 0);
        vec4 p1 = texelFetch(uSdfParams, ivec2(tx + 1, ty), 0);
        vec4 p2 = texelFetch(uSdfParams, ivec2(tx + 2, ty), 0);

        vec2 caster_c = p0.xy;
        vec2 caster_h = p0.zw;
        float r = p1.x;
        float sigma = max(p1.y, 1e-3);
        float spread = p1.z;
        int flags = int(floor(p1.w + 0.5));
        vec2 offset = p2.xy;

        vec2 sh_c = caster_c + offset;
        vec2 sh_h = caster_h + vec2(spread);
        float rs = clamp(r + spread, 0.0, max(min(sh_h.x, sh_h.y), 0.0));
        vec2 q = abs(vPos - sh_c) - sh_h + rs;
        float d = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - rs;
        float coverage = 0.5 * erfcApprox(d / (sigma * 1.41421356));

        float knock = 1.0;
        if ((flags & 1) != 0) {
            vec2 q_c = abs(vPos - caster_c) - caster_h + r;
            float d_caster = length(max(q_c, vec2(0.0))) + min(max(q_c.x, q_c.y), 0.0) - r;
            float cov_caster = clamp(0.5 - d_caster, 0.0, 1.0);
            knock = 1.0 - cov_caster;
        }

        float base_alpha = vColor.a * coverage * knock;
        if (base_alpha <= 0.0) {
            outColor = vec4(0.0);
        } else {
            uvec2 px = uvec2(floor(max(vPos, vec2(0.0))));
            float alpha = clamp(base_alpha + glassDither(px), 0.0, 1.0);
            outColor = vec4(vColor.rgb, alpha);
        }
    } else if (vMode > 2.5) {
        float alpha = texture(uR8Atlas, vUV).r;
        outColor = vec4(vColor.rgb, vColor.a * alpha);
    } else if (vMode > 1.5) {
        outColor = texture(uImage, vUV) * vColor;
    } else if (vMode > 0.5) {
        float d = texture(uAtlas, vUV).r;
        // Half the screen-space derivative gives a ~1 px AA ramp around the
        // 0.5 iso-line (full fwidth was ~2 px wide and read as blur).
        float w = max(0.5 * fwidth(d), 0.01);
        float alpha = smoothstep(0.5 - w, 0.5 + w, d);
        outColor = vec4(vColor.rgb, vColor.a * alpha);
    } else {
        outColor = vColor;
    }

    if (uRClipParam >= 0) {
        int ridx = clamp(uRClipParam, 0, 4095);
        int rtx = (ridx & 63) * 3;
        int rty = ridx >> 6;
        vec4 rp0 = texelFetch(uSdfParams, ivec2(rtx, rty), 0);
        vec4 rp1 = texelFetch(uSdfParams, ivec2(rtx + 1, rty), 0);
        vec2 rc = rp0.xy;
        vec2 rh = rp0.zw;
        float rr = rp1.x;
        vec2 rq = abs(vPos - rc) - rh + rr;
        float rd = length(max(rq, vec2(0.0))) + min(max(rq.x, rq.y), 0.0) - rr;
        float rw = max(0.5 * fwidth(rd), 1e-4);
        float rcov = 1.0 - smoothstep(-rw, rw, rd);
        outColor.a *= rcov;
    }
    if (outColor.a <= 0.0) {
        discard;
    }
    FragColor = outColor;
}
