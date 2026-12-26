#include <metal_stdlib>
using namespace metal;
struct HonbakoPaperUniforms {
    float2 viewport;
    float kind;
    float rotation;
    float radius;
    float apex;
    float sine;
    float cosine;
    float top;
    float sign;
    float mirrorsFront;
    float mirrorsBack;
};
struct HonbakoPaperVertex { float4 position [[position]]; float2 uv; float3 normal; };

float3 honbakoPaperPoint(float2 point, constant HonbakoPaperUniforms &u) {
    if (u.kind < 0.5f) { return float3(point.x, point.y, 0.0f); }
    if (u.kind < 1.5f) { return float3(-point.x, point.y, 0.0f); }
    if (point.x == 0.0f) { return float3(0.0f, point.y, 0.0f); }
    float x, y = point.y, z;
    if (u.kind < 2.5f) {
        const float angle = point.x / u.radius, halfSine = sin(angle * 0.5f);
        x = u.radius * sin(angle);
        z = u.radius * 2.0f * halfSine * halfSine;
    } else {
        const float height = max(1.0f, u.viewport.y);
        const bool top = u.top > 0.5f;
        const float localY = top ? point.y : height - point.y;
        const float distanceY = localY + u.apex, radius = length(float2(point.x, distanceY));
        const float azimuth = atan2(point.x, distanceY) / u.sine, coneRadius = radius * u.sine;
        const float halfSine = sin(azimuth * 0.5f), lift = 2.0f * halfSine * halfSine;
        const float along = (point.x * point.x + localY * localY + 2.0f * localY * u.apex) / (radius + u.apex);
        const float folded = along - coneRadius * u.sine * lift;
        x = coneRadius * sin(azimuth);
        y = top ? folded : height - folded;
        z = coneRadius * u.cosine * lift;
    }
    const float s = sin(u.rotation), c = cos(u.rotation);
    return float3(x * c - z * s, y, x * s + z * c);
}
vertex HonbakoPaperVertex honbakoPaperVertex(uint id [[vertex_id]],
    const device float2 *vertices [[buffer(0)]], constant HonbakoPaperUniforms &u [[buffer(1)]]) {
    const float2 uv = vertices[id];
    const float width = max(1.0f, u.viewport.x * 0.5f), height = max(1.0f, u.viewport.y);
    const float2 paper = float2(uv.x * width, uv.y * height);
    const float3 point = honbakoPaperPoint(paper, u);
    const float3 across = honbakoPaperPoint(paper + float2(0.5f, 0.0f), u) - honbakoPaperPoint(paper - float2(0.5f, 0.0f), u);
    const float3 along = honbakoPaperPoint(paper + float2(0.0f, 0.5f), u) - honbakoPaperPoint(paper - float2(0.0f, 0.5f), u);
    const float3 normal = cross(across, along);
    HonbakoPaperVertex out;
    out.position = float4(u.sign * point.x / width, 1.0f - 2.0f * point.y / height,
        clamp(0.8f - point.z / (max(u.viewport.x, height) * 2.0f), 0.01f, 0.99f), 1.0f);
    out.uv = uv;
    out.normal = float3(u.sign * normal.x, normal.y, normal.z);
    return out;
}
fragment float4 honbakoPaperFragment(HonbakoPaperVertex in [[stage_in]], bool front [[front_facing]],
    texture2d<float> face [[texture(0)]], texture2d<float> reverse [[texture(1)]],
    sampler printSampler [[sampler(0)]], constant HonbakoPaperUniforms &u [[buffer(1)]]) {
    const float2 mirrored = float2(1.0f - in.uv.x, in.uv.y);
    const float4 colour = front ? face.sample(printSampler, u.mirrorsFront > 0.5f ? mirrored : in.uv)
        : reverse.sample(printSampler, u.mirrorsBack > 0.5f ? mirrored : in.uv);
    if (colour.a < 0.005f) { discard_fragment(); }
    float3 normal = normalize(in.normal);
    if (normal.z < 0.0f) { normal = -normal; }
    const float3 light = float3(-0.4500f, -0.3000f, 0.8411f);
    const float lit = dot(normal, light) / light.z - 1.0f;
    const float shade = 1.0f + 0.08f * clamp(1.25f * lit, -1.0f, 0.5f);
    return float4(min(colour.rgb * shade, float3(colour.a)), colour.a);
}
