#include <metal_stdlib>
using namespace metal;

struct BoundFrame {
    float4x4 projection;
    float4 eye;
    float4 light;
};

struct BoundBook {
    float4x4 model;
    float4 size;
    float4 cloth;
    float4 pages;
};

struct BoundVertex { packed_float3 position; float part; packed_float3 normal; float ao; float2 uv; float2 extra; };

struct BoundOut {
    float4 position [[position]];
    float3 world;
    float3 local;
    float3 normal;
    float2 uv;
    float part [[flat]];
    float ao;
    float2 extra;
};

static float hash1(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
static float noise2(float2 p) {
    float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
    return mix(mix(hash1(i), hash1(i + float2(1, 0)), f.x), mix(hash1(i + float2(0, 1)), hash1(i + float2(1, 1)), f.x), f.y);
}
static float fbm(float2 p) { float a = 0, w = 0.5; for (int i = 0; i < 4; i++) { a += w * noise2(p); p = p * 2.03 + 17.1; w *= 0.5; } return a; }

struct BoundShadow { float4 rect; float4 shape; float4 color; };
struct BoundShadowOut { float4 position [[position]]; float2 p; float3 shape [[flat]]; float4 color [[flat]]; };

vertex BoundShadowOut boundShadowVertex(uint id [[vertex_id]], uint which [[instance_id]], constant BoundShadow *quads [[buffer(0)]], constant BoundFrame &f [[buffer(1)]]) {
    BoundShadow q = quads[which];
    float2 local = float2(id & 1 ? 1 : -1, id & 2 ? 1 : -1) * (q.rect.zw + q.shape.x * 3);
    BoundShadowOut o; o.position = f.projection * float4(q.rect.xy + local, 0, 1); o.p = local; o.shape = float3(q.rect.zw, q.shape.x); o.color = q.color;
    return o;
}

static float erfApprox(float x) { float s = sign(x), a = abs(x); x = 1 + (0.278393 + (0.230389 + 0.078108 * (a * a)) * a) * a; x *= x; return s - s / (x * x); }

fragment float4 boundShadowFragment(BoundShadowOut in [[stage_in]]) {
    float k = max(in.shape.z, 0.5) * 1.41421356;
    float2 a = (in.p + in.shape.xy) / k, b = (in.p - in.shape.xy) / k;
    float m = 0.25 * (erfApprox(a.x) - erfApprox(b.x)) * (erfApprox(a.y) - erfApprox(b.y)) * in.color.a;
    return float4(in.color.rgb * m, m);
}

vertex BoundOut boundVertex(uint id [[vertex_id]], const device BoundVertex *vertices [[buffer(0)]],
                            constant BoundFrame &f [[buffer(1)]], constant BoundBook &b [[buffer(2)]]) {
    BoundVertex v = vertices[id];
    float4 world = b.model * float4(float3(v.position), 1);
    BoundOut o;
    o.position = f.projection * world; o.world = world.xyz; o.local = float3(v.position);
    o.normal = float3(v.normal); o.uv = v.uv; o.part = v.part; o.ao = v.ao; o.extra = v.extra;
    return o;
}

fragment float4 boundFragment(BoundOut in [[stage_in]], constant BoundFrame &f [[buffer(1)]], constant BoundBook &b [[buffer(2)]]) {
    float3 n = normalize(in.normal);
    float2 lp = in.local.xy / b.size.w;
    float pixel = max(length(fwidth(lp)), 1e-4);
    int part = int(in.part + 0.5);
    bool hard = b.cloth.w > 0.5;
    float dark = f.light.w, rough = 0.6, gloss = 0.4, ao = in.ao;
    float3 base = b.cloth.rgb;

    if (part == 1 && hard) {
        float fade = saturate(1.1 - pixel * 1.4);
        float2 w = lp * 6.2831 * 1.15;
        float weave = sin(w.x) * sin(w.y), slub = fbm(float2(lp.x * 0.9, lp.y * 7)) + fbm(float2(lp.x * 7, lp.y * 0.9)) - 1;
        base *= 1 + slub * 0.20 + weave * 0.10 * fade;
        float2 slope = float2(cos(w.x) * sin(w.y), sin(w.x) * cos(w.y)) * 0.20 * fade + slub * 0.05;
        n = normalize(n - float3(slope, 0)); rough = 0.9; gloss = 0.22;
    } else if (part == 3) {
        float leaves = clamp(b.pages.x, 24.0, 420.0), lines = in.uv.y * leaves, width = max(fwidth(lines), 1e-4);
        float gap = smoothstep(0.55, 1.0, abs(fract(lines) - 0.5) * 2) * saturate(1.4 - width * 1.6);
        float broad = noise2(float2(in.uv.y * min(leaves, 90.0), in.uv.x * 0.012)) - 0.5;
        base = float3(0.925, 0.892, 0.815) * (1 + (hash1(float2(floor(lines), 3)) - 0.5) * 0.10 * saturate(1.3 - width) + broad * 0.13) * (1 - gap * 0.34);
        ao *= 1 - 0.55 * smoothstep(0.10, 0.0, min(in.uv.y, 1 - in.uv.y));
        rough = 0.95; gloss = 0.10;
    } else if (part == 4 && !hard) {
        base = float3(0.93, 0.92, 0.90);
    } else if (part == 6) {
        base = mix(b.cloth.rgb, float3(0.9, 0.87, 0.8), 0.55); rough = 0.9; gloss = 0.1;
    }

    float3 v = normalize(f.eye.xyz - in.world), l = normalize(f.light.xyz);
    float wrap = saturate((dot(n, l) + 0.12) / 1.12);
    float3 key = mix(float3(1.0, 0.978, 0.940) * 0.76, float3(1.0, 0.86, 0.70) * 0.96, dark);
    float3 sky = mix(float3(0.76, 0.77, 0.80) * 0.355, float3(0.24, 0.24, 0.30) * 0.60, dark);
    float up = 0.5 + 0.5 * n.z;
    float3 c = base * (key * wrap * 1.12 + (sky * up + sky * 0.35 * saturate(n.y)) * ao);
    rough = saturate(rough + length(fwidth(n)) * 0.9);
    c += key * pow(saturate(dot(n, normalize(l + v))), mix(160.0, 14.0, rough)) * gloss * mix(0.34, 0.06, rough) * 0.72 * ao;
    c += base * saturate(-n.y * 0.9) * mix(0.36, 0.12, dark) * ao;
    c = max(c, 0);
    return float4(c / (1 + max(c - 0.86, 0) * 0.55), 1);
}
