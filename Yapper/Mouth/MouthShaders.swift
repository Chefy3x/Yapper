import Foundation

/// The Loud Mouth's Metal shaders, compiled when the renderer starts (a fraction of a second, once)
/// so building Yapper doesn't need Xcode's separate Metal toolchain.
///
/// They match tools/mouth/build_mouth.py: the lips and hidden skin are bent by the bones on the GPU
/// (Blender's armature: weights normalised by their total) with normals rebuilt from the bent
/// faces; surfaces are flat colour or matte cel bands from one sun plus the world's faint light, with
/// the lips' darker inner band and crease strokes in (s, t); the ink outline is a pushed-out
/// back-face shell; holdout skin leaves the pixel clear. Painted surfaces (tools/mouth/detail.py) add
/// a hand-made map on top: ink creases, lights, feathered shade, plus a bounce light and the upper
/// lip's shadow on the teeth.
enum MouthShaders {
    static let source = #"""
#include <metal_stdlib>
using namespace metal;

// ---------- skinning ----------

kernel void mouth_skin(uint i [[thread_position_in_grid]],
                       const device float3 *rest [[buffer(0)]],
                       const device uint *start [[buffer(1)]],
                       const device ushort *bone [[buffer(2)]],
                       const device float *value [[buffer(3)]],
                       constant float4x4 *bones [[buffer(4)]],
                       device float3 *out [[buffer(5)]],
                       constant uint &count [[buffer(6)]]) {
    if (i >= count) return;
    float4 p = float4(rest[i], 1);
    float4 sum = 0;
    float total = 0;
    for (uint k = start[i]; k < start[i + 1]; k++) {
        float w = value[k];
        sum += w * (bones[bone[k]] * p);
        total += w;
    }
    out[i] = total > 1e-4 ? sum.xyz / total : rest[i];
}

// Smooth vertex normals weighted by each corner's angle, as Blender computes them. `corners` lists,
// per vertex, the triangle corners it sits on (triangle * 3 + corner).
kernel void mouth_normals(uint i [[thread_position_in_grid]],
                          const device float3 *p [[buffer(0)]],
                          const device uint *index [[buffer(1)]],
                          const device uint *start [[buffer(2)]],
                          const device uint *corners [[buffer(3)]],
                          device float3 *out [[buffer(4)]],
                          constant uint &count [[buffer(5)]]) {
    if (i >= count) return;
    float3 n = 0;
    for (uint k = start[i]; k < start[i + 1]; k++) {
        uint t = corners[k] / 3, j = corners[k] % 3;
        float3 a = p[index[3 * t]], b = p[index[3 * t + 1]], c = p[index[3 * t + 2]];
        float3 f = cross(b - a, c - a);
        float len = length(f);
        if (len < 1e-12) continue;
        float3 e1 = j == 0 ? b - a : (j == 1 ? a - b : a - c);
        float3 e2 = j == 0 ? c - a : (j == 1 ? c - b : b - c);
        float d = dot(e1, e2) / max(1e-12, length(e1) * length(e2));
        n += (f / len) * acos(clamp(d, -1.0, 1.0));
    }
    float l = length(n);
    out[i] = l > 1e-12 ? n / l : float3(0, 0, 1);
}

// ---------- drawing ----------

struct MouthDraw {
    float4x4 model;      // rig space -> world (Blender axes)
    float4x4 viewProj;   // world -> clip (orthographic)
    float4x4 bone;       // mesh -> rig space, before the head turns
    float4 light;        // towards the sun, world
    float4 misc;         // x outline push, y diffuse (albedo / pi), z world light
};

struct MouthMaterial {
    float4 params;       // x kind (0 flat, 1 cel, 2 holdout, 3 paint), y band count, z stroke count, w inner band t
    float4 bandAt;       // brightness each cel band starts at
    float4 bandColor[4];
    float4 bandTint;     // xyz inner band tint, w stroke width
    float4 strokes[4];   // u0, v0, v1, bend
    float4 strokeColor;
    float4 color;        // flat colour
    float4 inkColor;     // painted: w 1 when there are ink strokes
    float4 lightColor;   // w 1 when there are painted lights
    float4 bounce;       // xyz towards the bounce light, w cut
    float4 bounceColor;  // w the band it stays under
    float4 lipShade;     // xyz colour, w how far below the upper lip it falls
    float4 shade;        // x the brightness the map's shade covers
};
constant int rimCount = 256;     // the upper lip's edge height, evenly over rimSpan of x, centred
constant float rimSpan = 2.6;

struct MouthOut {
    float4 position [[position]];
    float3 normal;
    float2 uv;
    float2 rig;          // x and z in rig space
};

vertex MouthOut mouth_vertex(uint vid [[vertex_id]],
                             const device float3 *position [[buffer(0)]],
                             const device float3 *normal [[buffer(1)]],
                             const device float3 *hull [[buffer(2)]],
                             const device float2 *uv [[buffer(3)]],
                             const device float *ink [[buffer(4)]],
                             constant MouthDraw &draw [[buffer(5)]]) {
    float3 p = position[vid] + hull[vid] * (draw.misc.x * ink[vid]);
    MouthOut out;
    out.position = draw.viewProj * (draw.model * float4(p, 1));
    out.normal = (draw.model * float4(normal[vid], 0)).xyz;
    out.uv = uv[vid];
    out.rig = (draw.bone * float4(p, 1)).xz;
    return out;
}

// 0 below the edge, 1 above it, blended across about one pixel.
static float over(float value, float edge, float width) {
    return clamp((value - edge) / max(width, 1e-5) + 0.5, 0.0, 1.0);
}

// A painted surface at one point. `soft` is how wide an edge is, as a share of a pixel's change.
static float3 painted(constant MouthMaterial &m, float v, float dv, float back, float dback, float4 map,
                      float dmap, float under, float dunder) {
    int bands = int(m.params.y);
    v += (map.b - 0.5) * m.shade.x;
    float3 c = m.bandColor[0].rgb;
    for (int i = 1; i < bands; i++) c = mix(c, m.bandColor[i].rgb, over(v, m.bandAt[i], dv));
    c = mix(c, m.bounceColor.rgb, over(back, m.bounce.w, dback) * (1 - over(v, m.bounceColor.w, dv)));
    c = mix(c, m.lipShade.rgb, over(under, 0, dunder));
    c = mix(c, m.lightColor.rgb, m.lightColor.w * over(map.g, 0.5, dmap));
    return mix(c, m.inkColor.rgb, m.inkColor.w * over(map.r, 0.5, dmap));
}

fragment float4 mouth_fragment(MouthOut in [[stage_in]], bool front [[front_facing]],
                               constant MouthMaterial &m [[buffer(0)]],
                               constant MouthDraw &draw [[buffer(1)]],
                               constant float *rim [[buffer(2)]],
                               texture2d<float> map [[texture(0)]]) {
    int kind = int(m.params.x);
    if (kind == 2) return float4(0);
    if (kind == 0) return float4(m.color.rgb, 1);

    float3 n = normalize(in.normal);
    if (!front) n = -n;
    float v = draw.misc.y * max(0.0, dot(n, draw.light.xyz)) + draw.misc.z;
    float dv = fwidth(v);
    if (kind == 3) {
        // four points in the pixel, so a thin stroke fades out instead of breaking up
        constexpr sampler smp(filter::linear, mip_filter::linear, address::clamp_to_edge);
        float back = dot(n, m.bounce.xyz), dback = fwidth(back);
        float2 ux = dfdx(in.uv), uy = dfdy(in.uv), rx = dfdx(in.rig), ry = dfdy(in.rig);
        float vx = dfdx(v), vy = dfdy(v);
        float4 whole = map.sample(smp, in.uv);
        float dmap = max(fwidth(whole.r), fwidth(whole.g));
        const float2 at[4] = {float2(-0.125, -0.375), float2(0.375, -0.125), float2(-0.375, 0.125), float2(0.125, 0.375)};
        float3 sum = 0;
        for (int i = 0; i < 4; i++) {
            float2 o = at[i];
            float2 p = in.rig + o.x * rx + o.y * ry;
            float x = clamp(((p.x - 0.03) / rimSpan + 0.5) * rimCount - 0.5, 0.0, float(rimCount - 1));
            int k = min(int(x), rimCount - 2);
            float under = p.y - (mix(rim[k], rim[k + 1], x - k) - m.lipShade.w);
            float4 t = map.sample(smp, in.uv + o.x * ux + o.y * uy, gradient2d(ux * 0.5, uy * 0.5));
            sum += painted(m, v + o.x * vx + o.y * vy, dv * 0.5, back, dback, t, dmap * 0.5, under, fwidth(in.rig.y) * 0.5);
        }
        return float4(sum / 4, 1);
    }
    float3 c = m.bandColor[0].rgb;
    int bands = int(m.params.y);
    for (int i = 1; i < bands; i++) c = mix(c, m.bandColor[i].rgb, over(v, m.bandAt[i], dv));

    float2 st = in.uv;
    if (m.params.w > 0) {
        float inner = 1 - over(st.y, m.params.w, fwidth(st.y));
        c = mix(c, c * m.bandTint.rgb, inner);
    }
    int strokes = int(m.params.z);
    float hit = 0;
    for (int i = 0; i < strokes; i++) {
        float4 s = m.strokes[i];
        float mid = st.y - (s.y + s.z) * 0.5;
        float du = abs(st.x - s.x - mid * mid * s.w);
        float along = 1 - abs(mid) / ((s.z - s.y) * 0.5);
        float w = pow(max(along, 0.0), 0.35) * m.bandTint.w;
        float px = fwidth(du);
        hit = max(hit, (1 - over(du, w, px)) * clamp(w / max(px, 1e-5), 0.0, 1.0));
    }
    c = mix(c, m.strokeColor.rgb, hit);
    return float4(c, 1);
}
"""#
}
