#pragma once

// Compiled when the app starts, so building needs no separate Metal toolchain.
inline constexpr const char *kShaderSource = R"MSL(
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float2 center;
    float radius;
    float longitude;
    float latitude;
    float saltOpacity;
    float mix;
    float hasSalt;
    float hasMotion;
    float unused;
};

struct Varying { float4 position [[position]]; };

vertex Varying screenTriangle(uint id [[vertex_id]]) {
    float2 p = float2((id << 1) & 2, id & 2);
    return { float4(p * 2.0 - 1.0, 0.0, 1.0) };
}

constant float2 kGrid = float2(1152.0, 721.0);
constant float kDistance = 6.0;   // camera distance in Earth radii

// Catmull-Rom passes through every model value; bilinear shows the 17-mile grid as diamonds.
static float sampleField(texture2d<float> field, float2 cell) {
    constexpr sampler s(filter::linear, s_address::repeat, t_address::clamp_to_edge);
    float2 base = floor(cell - 0.5) + 0.5;
    float2 f = cell - base;
    float2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
    float2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
    float2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));
    float2 w3 = f * f * (-0.5 + 0.5 * f);
    float2 w12 = w1 + w2;
    float2 p0 = (base - 1.0) / kGrid;
    float2 p12 = (base + w2 / w12) / kGrid;
    float2 p3 = (base + 2.0) / kGrid;
    float sum =
        (field.sample(s, float2(p0.x, p0.y), level(0)).r * w0.x + field.sample(s, float2(p12.x, p0.y), level(0)).r * w12.x + field.sample(s, float2(p3.x, p0.y), level(0)).r * w3.x) * w0.y +
        (field.sample(s, float2(p0.x, p12.y), level(0)).r * w0.x + field.sample(s, float2(p12.x, p12.y), level(0)).r * w12.x + field.sample(s, float2(p3.x, p12.y), level(0)).r * w3.x) * w12.y +
        (field.sample(s, float2(p0.x, p3.y), level(0)).r * w0.x + field.sample(s, float2(p12.x, p3.y), level(0)).r * w12.x + field.sample(s, float2(p3.x, p3.y), level(0)).r * w3.x) * w3.y;
    return max(sum, 0.0);
}

fragment float4 globe(Varying in [[stage_in]],
                      constant Uniforms &u [[buffer(0)]],
                      texture2d<float> earth [[texture(0)]],
                      texture2d<float> fieldA [[texture(1)]],
                      texture2d<float> fieldB [[texture(2)]],
                      texture2d<float> ramp [[texture(3)]],
                      texture2d<float> motion [[texture(4)]]) {
    float2 p = (in.position.xy - u.center) / u.radius;
    p.y = -p.y;
    float r = length(p);

    // Rim light favors the upper left, like a sun just behind that edge.
    float side = 0.55 + 0.45 * dot(p / max(r, 1e-4), normalize(float2(-0.6, 0.8)));
    float3 air = float3(0.10, 0.34, 0.95);
    float above = max(r - 1.0, 0.0);
    float3 color = air * side * (0.17 * exp(-above * 75.0) + 0.012 * exp(-above * 14.0));
    // The glow ends inside the drawn square, so the square's edge never shows.
    color *= 1.0 - smoothstep(1.06, 1.24, r);

    float edge = 1.0 / u.radius;
    float coverage = 1.0 - smoothstep(1.0 - edge, 1.0 + edge, r);

    // Derivatives need every pixel of a quad to run this, so clamp to the disc instead of branching.
    float2 q = p * min(1.0, 0.9999 / max(r, 1e-4));
    float3 ray = normalize(float3(q * kDistance / sqrt(kDistance * kDistance - 1.0), -kDistance));
    float b = kDistance * ray.z;
    float3 n = float3(0, 0, kDistance) + ray * (-b - sqrt(max(b * b - kDistance * kDistance + 1.0, 0.0)));
    float facing = saturate(dot(n, -ray));

    float cl = cos(u.latitude), sl = sin(u.latitude);
    float3 g = float3(n.x, n.y * cl + n.z * sl, n.z * cl - n.y * sl);
    float lat = asin(clamp(g.y, -1.0, 1.0));
    float lon = atan2(g.x, g.z) + u.longitude;

    float2 uv = float2(lon / (2.0 * M_PI_F) + 0.5, 0.5 - lat / M_PI_F);
    float2 dx = dfdx(uv), dy = dfdy(uv);
    dx.x -= round(dx.x);
    dy.x -= round(dy.x);
    constexpr sampler es(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge, max_anisotropy(8));
    float3 surface = earth.sample(es, uv, gradient2d(dx, dy)).rgb;
    surface = surface * 1.55 + float3(0.0010, 0.0022, 0.0060);
    surface *= mix(0.35, 1.0, smoothstep(0.0, 0.55, facing));

    // Black Marble's Antarctica is a flat pale fill. Dim it so it does not outshine the salt.
    surface *= mix(0.4, 1.0, smoothstep(-1.12, -1.02, lat));

    if (u.hasSalt > 0.5) {
        float2 cell = float2((lon / (2.0 * M_PI_F) + 0.5) * 1152.0 + 0.5, (lat / M_PI_F + 0.5) * 720.0 + 0.5);
        cell.x -= 1152.0 * floor(cell.x / 1152.0);
        // Slide both real fields along the estimated movement. At mix 0 and 1 this is exactly NASA's field.
        constexpr sampler ms(filter::linear, s_address::repeat, t_address::clamp_to_edge);
        float2 at = (float2((cell.x - 0.5) * 0.5, (cell.y - 0.5) * 0.5) + 0.5) / float2(576.0, 361.0);
        float2 moved = u.hasMotion * motion.sample(ms, at, level(0)).rg;
        float depth = mix(sampleField(fieldA, cell - moved * u.mix), sampleField(fieldB, cell + moved * (1.0 - u.mix)), u.mix);
        float t = sqrt(saturate(depth / 0.25));
        constexpr sampler rs(filter::linear, address::clamp_to_edge);
        float4 salt = ramp.sample(rs, float2((t * 511.0 + 0.5) / 512.0, 0.5), level(0));
        float cover = salt.a * u.saltOpacity;
        surface = mix(surface, salt.rgb, cover);
        // Salt haze scatters city light, so lights under it get a soft warm halo.
        float3 near = earth.sample(es, uv, level(2.5)).rgb, wide = earth.sample(es, uv, level(4.0)).rgb;
        float warm = max(near.r - near.b * 1.05, 0.0) + max(wide.r - wide.b * 1.05, 0.0);
        surface += float3(1.0, 0.72, 0.42) * warm * cover * 0.9;
    }

    float rim = pow(1.0 - facing, 5.0);
    surface += air * side * rim * 0.24;
    color = mix(color, surface, coverage);

    // A fixed half-step of noise hides 8-bit banding in the dark gradients.
    float noise = fract(52.9829189 * fract(dot(in.position.xy, float2(0.06711056, 0.00583715)))) - 0.5;
    float3 encoded = select(1.055 * pow(max(color, 0.0), 1.0 / 2.4) - 0.055, color * 12.92, color <= 0.0031308);
    return float4(encoded + noise / 255.0, 1.0);
}
)MSL";
