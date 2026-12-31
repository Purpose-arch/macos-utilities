import Foundation

enum ShaderSource {
    static let metal = #"""
#include <metal_stdlib>
using namespace metal;

struct ShaderUniforms {
    float2 resolution; float phase; float seed;
    float scale; float density; float lineWidth; float warpStrength;
    float glow; float contrast; float vignette; float grain;
    int noiseType; float contourOverlay; float padding0; float padding1;
    float4 bgColor; float4 primaryColor; float4 accentColor;
};

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex VertexOut vertexMain(uint vid [[vertex_id]]) {
    float2 p[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
    VertexOut o;
    o.position = float4(p[vid], 0.0, 1.0);
    o.uv = p[vid] * 0.5 + 0.5;
    return o;
}

constant float3x3 R = float3x3(
    float3(0.0, 0.8, 0.6),
    float3(-0.8, 0.36, -0.48),
    float3(-0.6, -0.48, 0.64)
);

static inline float3 h33(float3 p) {
    p = fract(p * float3(0.1031, 0.1030, 0.0973));
    p += dot(p, p.yxz + 33.33);
    return fract((p.xxy + p.yxx) * p.zyx);
}

static inline float ign(float2 p) {
    return fract(52.9829189 * fract(dot(p, float2(0.06711056, 0.00583715))));
}

static inline float spow(float x, float y) {
    return pow(max(x, 1e-5), y);
}

static inline float3 m289(float3 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
static inline float4 m289(float4 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
static inline float4 pm(float4 x) { return m289(((x * 34.0) + 1.0) * x); }

static float snoise(float3 v) {
    const float2 C = float2(1.0 / 6.0, 1.0 / 3.0);
    const float4 D = float4(0.0, 0.5, 1.0, 2.0);
    float3 i = floor(v + dot(v, C.yyy)), x0 = v - i + dot(i, C.xxx);
    float3 g = step(x0.yzx, x0.xyz), l = 1.0 - g, i1 = min(g.xyz, l.zxy), i2 = max(g.xyz, l.zxy);
    float3 x1 = x0 - i1 + C.xxx, x2 = x0 - i2 + C.yyy, x3 = x0 - D.yyy;
    i = m289(i);
    float4 p = pm(pm(pm(i.z + float4(0.0, i1.z, i2.z, 1.0)) + i.y + float4(0.0, i1.y, i2.y, 1.0)) + i.x + float4(0.0, i1.x, i2.x, 1.0));
    float3 ns = 0.142857142857 * D.wyz - D.xzx;
    float4 j = p - 49.0 * floor(p * ns.z * ns.z), x_ = floor(j * ns.z), y_ = floor(j - 7.0 * x_);
    float4 x = x_ * ns.x + ns.yyyy, y = y_ * ns.x + ns.yyyy, h = 1.0 - abs(x) - abs(y);
    float4 b0 = float4(x.xy, y.xy), b1 = float4(x.zw, y.zw);
    float4 s0 = floor(b0) * 2.0 + 1.0, s1 = floor(b1) * 2.0 + 1.0, sh = -step(h, float4(0.0));
    float4 a0 = b0.xzyw + s0.xzyw * sh.xxyy, a1 = b1.xzyw + s1.xzyw * sh.zzww;
    float3 p0 = float3(a0.xy, h.x), p1 = float3(a0.zw, h.y), p2 = float3(a1.xy, h.z), p3 = float3(a1.zw, h.w);
    float4 nr = 1.79284291400159 - 0.85373472095314 * float4(dot(p0, p0), dot(p1, p1), dot(p2, p2), dot(p3, p3));
    p0 *= nr.x; p1 *= nr.y; p2 *= nr.z; p3 *= nr.w;
    float4 m = max(0.6 - float4(dot(x0, x0), dot(x1, x1), dot(x2, x2), dot(x3, x3)), 0.0);
    m = m * m;
    return 42.0 * dot(m * m, float4(dot(p0, x0), dot(p1, x1), dot(p2, x2), dot(p3, x3)));
}

static float fbm(float3 p, int oct) {
    float v = 0.0, a = 0.5, n = 0.0;
    for (int i = 0; i < oct; i++) {
        v += a * snoise(p);
        n += a;
        p = R * (p * 1.98) + float3(1.7, -2.9, 1.3);
        a *= 0.46;
    }
    return v / max(n, 1e-4);
}

static inline float gy(float3 p) { return dot(sin(p), cos(p.yzx)); }

static float gyFbm(float3 p, int oct, float w) {
    float s = 0.0, a = 0.55, n = 0.0;
    for (int i = 0; i < oct; i++) {
        s += a * gy(p + w * float3(0.32 * sin(p.z), 0.32 * cos(p.x), 0.0));
        n += a;
        p = R * (p * 1.82) + float3(1.31, -0.77, 0.53);
        a *= 0.44;
    }
    return s / max(n, 1e-4);
}

static float ridge(float3 p, int oct) {
    float s = 0.0, a = 0.56, w = 1.0, n = 0.0;
    for (int i = 0; i < oct; i++) {
        float k = 1.0 - abs(snoise(p));
        k = k * k * w;
        w = clamp(k * 1.65, 0.12, 1.0);
        s += k * a;
        n += a;
        p = R * (p * 2.02) + float3(3.1, 1.7, -2.3);
        a *= 0.46;
    }
    return s / max(n, 1e-4);
}

static float3 xTurb(float3 p, float t, float s) {
    float3 a = p;
    float f = 1.15;
    for (int i = 0; i < 5; i++) {
        a += (s * 0.58 / f) * sin(a.yzx * f + t + float(i) * 1.71);
        a = R * a;
        f *= 1.48;
    }
    return a;
}

static float3 voro(float3 p) {
    float3 n = floor(p), f = fract(p), mg = float3(0.0), mr = float3(0.0), id = float3(0.0);
    float md = 8.0;
    for (int z = -1; z <= 1; z++)
        for (int y = -1; y <= 1; y++)
            for (int x = -1; x <= 1; x++) {
                float3 g = float3(float(x), float(y), float(z)), o = h33(n + g), r = g + o - f;
                float d = dot(r, r);
                if (d < md) { md = d; mr = r; mg = g; id = o; }
            }
    float ed = 8.0;
    for (int z = -1; z <= 1; z++)
        for (int y = -1; y <= 1; y++)
            for (int x = -1; x <= 1; x++) {
                float3 g = mg + float3(float(x), float(y), float(z)), o = h33(n + g), r = g + o - f, df = r - mr;
                if (dot(df, df) > 1e-4) ed = min(ed, dot(0.5 * (mr + r), normalize(df)));
            }
    return float3(sqrt(md), ed, id.x);
}

static inline float3 sPos(float2 p, float ph, float rad, float sd) {
    return float3(p.x + sin(ph) * rad * 0.44, p.y - sin(ph) * rad * 0.31, cos(ph) * rad + sd * 0.19);
}

static float isoline(float f, float den, float th) {
    float sc = f * den, d = abs(fract(sc - 0.5) - 0.5), fw = max(fwidth(sc), 1e-4), hw = th * fw * 0.72;
    return 1.0 - smoothstep(hw * 0.30, hw * 1.45, d);
}

static float topoH(float3 p, float ws) {
    float3 w = float3(fbm(p * 0.58 + float3(2.1, 1.4, 0.0), 2), fbm(p * 0.58 + float3(-1.9, 4.3, 3.1), 2), 0.0) * (ws * 0.78);
    return clamp(fbm(p * 0.72 + w, 3) * 0.58 + 0.5, 0.0, 1.0);
}

static float silkH(float3 p, float ws, thread float3 &qo, thread float3 &ro) {
    float3 q = float3(fbm(p * 0.72, 3), fbm(p * 0.72 + float3(5.2, 1.3, 2.4), 3), 0.0);
    float s = ws * 1.15;
    float3 r = float3(fbm(p * 0.72 + q * s + float3(1.7, 9.2, 0.5), 3), fbm(p * 0.72 + q * s + float3(8.3, 2.8, 1.9), 3), 0.0);
    qo = q; ro = r;
    return clamp(fbm(p * 0.72 + r * (ws * 0.95), 3) * 0.62 + 0.5, 0.0, 1.0);
}

static inline float3 litSilk(float3 base, float3 n, float3 pr, float3 ac, float gl, float mask) {
    float3 ld = normalize(float3(0.55, 0.68, 0.85));
    float3 vd = float3(0.0, 0.0, 1.0);
    float3 hv = normalize(ld + vd);
    float diff = clamp(dot(n, ld) * 0.5 + 0.5, 0.0, 1.0);
    float spec = spow(clamp(dot(n, hv), 0.0, 1.0), 36.0) * mask;
    return base * (0.55 + 0.55 * diff) + ac * spec * (0.30 + gl * 0.65);
}

// Shared post-processing with aspect-ratio-corrected vignette + subtle IGN dithering
static inline float4 applyPost(float3 col, float2 uv, float2 pixelPos, float2 asp, constant ShaderUniforms &u) {
    float normAspect = length((uv - 0.5) * asp) / max(length(asp * 0.5), 1e-4);
    col *= 1.0 - smoothstep(0.32, 1.18, normAspect) * u.vignette;
    col += (ign(pixelPos + float2(u.phase * 17.3, u.phase * 9.7)) - 0.5) * u.grain;
    return float4(clamp(col, 0.0, 1.0), 1.0);
}

fragment float4 fragmentTopographic(VertexOut in [[stage_in]], constant ShaderUniforms &u [[buffer(0)]]) {
    float2 asp = float2(u.resolution.x / max(u.resolution.y, 1.0), 1.0);
    float2 p = (in.uv - 0.5) * asp * u.scale;
    float3 bg = u.bgColor.rgb, pr = u.primaryColor.rgb, ac = u.accentColor.rgb;
    float3 pos = sPos(p, u.phase, 0.62, u.seed);
    float h = topoH(pos, u.warpStrength);
    float sh = spow(h, max(u.contrast * 1.35, 0.4));
    float3 col = mix(bg * 0.88, mix(bg, pr, 0.22), sh * 0.58);
    float mn = isoline(h, u.density, u.lineWidth);
    float mj = isoline(h, u.density * 0.25, u.lineWidth * 1.45);
    float hd = abs(fract(h * u.density - 0.5) - 0.5);
    float hl = exp(-hd * (18.0 - u.glow * 9.5)) * u.glow * 0.28;
    col += mix(pr, ac, h) * hl;
    float3 lCol = mix(pr, ac, smoothstep(0.32, 0.92, h) * 0.72);
    col = mix(col, lCol, mn * 0.92);
    col = mix(col, ac, mj * 0.62);
    return applyPost(col, in.uv, in.position.xy, asp, u);
}

fragment float4 fragmentDomainWarp(VertexOut in [[stage_in]], constant ShaderUniforms &u [[buffer(0)]]) {
    float2 asp = float2(u.resolution.x / max(u.resolution.y, 1.0), 1.0);
    float2 p = (in.uv - 0.5) * asp * u.scale;
    float3 bg = u.bgColor.rgb, pr = u.primaryColor.rgb, ac = u.accentColor.rgb;
    float3 pos = sPos(p, u.phase, 0.62, u.seed);
    float3 q, r;
    float f = silkH(pos, u.warpStrength, q, r);
    float e = 0.04;
    float3 d1, d2;
    float fx = silkH(pos + float3(e, 0.0, 0.0), u.warpStrength, d1, d2);
    float fy = silkH(pos + float3(0.0, e, 0.0), u.warpStrength, d1, d2);
    float3 n = normalize(float3((f - fx) * 9.0, (f - fy) * 9.0, 1.0));
    float v = spow(f, max(u.contrast * 1.25, 0.35));
    float qm = clamp(length(q.xy) * 0.75, 0.0, 1.0);
    float rm = clamp(r.x * 0.5 + 0.5, 0.0, 1.0);
    float3 sc = mix(bg, pr, smoothstep(0.28, 0.88, v) * 0.86);
    sc = mix(sc, ac, smoothstep(0.58, 0.98, v * 0.7 + rm * 0.35) * (0.45 + u.glow * 0.35));
    sc = mix(sc, bg * 0.65, smoothstep(0.45, 1.0, qm) * 0.32);
    float3 col = litSilk(sc, n, pr, ac, u.glow, smoothstep(0.25, 0.85, v));
    if (u.contourOverlay > 0.02) col = mix(col, ac, isoline(f, u.density * 0.72, u.lineWidth * 0.9) * u.contourOverlay * 0.78);
    return applyPost(col, in.uv, in.position.xy, asp, u);
}

fragment float4 fragmentGyroid(VertexOut in [[stage_in]], constant ShaderUniforms &u [[buffer(0)]]) {
    float2 asp = float2(u.resolution.x / max(u.resolution.y, 1.0), 1.0);
    float2 p = (in.uv - 0.5) * asp * u.scale;
    float3 bg = u.bgColor.rgb, pr = u.primaryColor.rgb, ac = u.accentColor.rgb;
    float3 pos = sPos(p, u.phase, 0.62, u.seed);
    float3 gp = pos * 1.85;
    float g1 = gyFbm(gp, 3, u.warpStrength * 0.95);
    float g2 = gyFbm(gp * 0.6 + float3(g1 * u.warpStrength * 0.55), 2, u.warpStrength * 0.6);
    float fd = 0.5 + 0.5 * sin(g1 * 2.4 + g2 * 1.9);
    float v = spow(clamp(fd, 0.0, 1.0), max(u.contrast * 1.4, 0.4));
    float ridgeG = exp(-abs(g1) * (7.5 - u.glow * 3.2));
    float3 col = mix(bg, pr, smoothstep(0.28, 0.92, v) * 0.78);
    col += mix(pr, ac, smoothstep(0.35, 0.95, v)) * ridgeG * (0.28 + u.glow * 0.55);
    col = mix(col, ac, smoothstep(0.76, 0.99, v) * 0.42);
    if (u.contourOverlay > 0.02) col = mix(col, mix(pr, ac, v), isoline(fd, u.density * 0.68, u.lineWidth) * u.contourOverlay * 0.76);
    return applyPost(col, in.uv, in.position.xy, asp, u);
}

fragment float4 fragmentVoronoi(VertexOut in [[stage_in]], constant ShaderUniforms &u [[buffer(0)]]) {
    float2 asp = float2(u.resolution.x / max(u.resolution.y, 1.0), 1.0);
    float2 p = (in.uv - 0.5) * asp * u.scale;
    float3 bg = u.bgColor.rgb, pr = u.primaryColor.rgb, ac = u.accentColor.rgb;
    float3 pos = sPos(p, u.phase, 0.62, u.seed);
    float3 wp = pos * 1.38;
    wp.xy += float2(fbm(pos * 0.55 + float3(1.1, 2.2, 3.3), 2), fbm(pos * 0.55 + float3(-3.3, 1.4, 2.1), 2)) * (u.warpStrength * 0.42);
    float3 c = voro(wp);
    float f1 = c.x, ed = c.y, cid = c.z;
    float cs = exp(-ed * (16.5 - u.glow * 7.0)) * (0.55 + u.glow * 0.65);
    float sr = 1.0 - smoothstep(0.0, 0.018 + u.lineWidth * 0.010, ed);
    float dm = spow(clamp(1.0 - f1 * 1.05, 0.0, 1.0), max(u.contrast * 1.55, 0.45));
    float3 col = mix(bg * 0.85, pr, dm * (0.16 + cid * 0.18));
    col += mix(pr, ac, smoothstep(0.0, 0.10, 0.10 - ed)) * cs * 0.88;
    col = mix(col, ac, sr * (0.45 + u.glow * 0.40));
    if (u.contourOverlay > 0.02) col = mix(col, mix(pr, ac, 0.75), isoline(f1, u.density * 0.72, u.lineWidth * 0.85) * u.contourOverlay * 0.62);
    return applyPost(col, in.uv, in.position.xy, asp, u);
}

fragment float4 fragmentRidge(VertexOut in [[stage_in]], constant ShaderUniforms &u [[buffer(0)]]) {
    float2 asp = float2(u.resolution.x / max(u.resolution.y, 1.0), 1.0);
    float2 p = (in.uv - 0.5) * asp * u.scale;
    float3 bg = u.bgColor.rgb, pr = u.primaryColor.rgb, ac = u.accentColor.rgb;
    float3 pos = sPos(p, u.phase, 0.62, u.seed);
    float3 w = float3(fbm(pos * 0.62 + float3(4.2, -2.1, 1.3), 2), fbm(pos * 0.62 + float3(-1.8, 3.9, 5.2), 2), 0.0) * (u.warpStrength * 0.85);
    float v = clamp(ridge(pos * 0.82 + w, 4), 0.0, 1.0);
    float sh = spow(v, max(u.contrast * 2.15, 0.55));
    float vein = smoothstep(0.62, 0.96, v);
    float glowV = exp(-max(1.0 - v, 0.0) * (9.5 - u.glow * 4.2));
    float3 col = mix(bg * 0.85, pr, sh * 0.75);
    col += pr * glowV * u.glow * 0.38;
    col = mix(col, ac, vein * (0.72 + u.glow * 0.28));
    if (u.contourOverlay > 0.02) col = mix(col, ac, isoline(v, u.density * 0.58, u.lineWidth * 0.82) * u.contourOverlay * 0.52);
    return applyPost(col, in.uv, in.position.xy, asp, u);
}

fragment float4 fragmentTurbulence(VertexOut in [[stage_in]], constant ShaderUniforms &u [[buffer(0)]]) {
    float2 asp = float2(u.resolution.x / max(u.resolution.y, 1.0), 1.0);
    float2 p = (in.uv - 0.5) * asp * u.scale;
    float3 bg = u.bgColor.rgb, pr = u.primaryColor.rgb, ac = u.accentColor.rgb;
    float3 pos = sPos(p, u.phase, 0.62, u.seed);
    float3 tb = xTurb(pos * 1.12, sin(u.phase) * 0.75 + cos(u.phase) * 0.45, max(u.warpStrength * 0.95, 0.25));
    float g = gy(tb * 1.65) * 0.5 + 0.5;
    float f = sin(tb.x * 1.4 + cos(tb.y * 1.3 + tb.z)) * 0.5 + 0.5;
    float cb = mix(g, f, 0.45);
    float v = spow(clamp(cb, 0.0, 1.0), max(u.contrast * 1.55, 0.45));
    float rb = isoline(cb, u.density * 0.78, u.lineWidth * 1.05);
    float band = spow(clamp(abs(sin(cb * 3.14159265 * max(u.density * 0.38, 1.0))), 0.0, 1.0), 14.0);
    float3 col = mix(bg * 0.88, pr, smoothstep(0.32, 0.96, v) * 0.68);
    col += mix(pr, ac, g) * band * (0.24 + u.glow * 0.55);
    col = mix(col, mix(pr, ac, smoothstep(0.25, 0.88, f)), rb * 0.90);
    return applyPost(col, in.uv, in.position.xy, asp, u);
}
"""#
}
