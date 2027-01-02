#pragma once

// Compiled when the app starts, so building needs no separate Metal toolchain.
// CLOSE is 1 for the shaders of a closer view. Those of the whole globe have none of it, so their pictures stay the same to the bit.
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
    float colorStep;   // 1/255 or 1/1023, for the dither
    float scaleTop;
    float beyondRate;
    packed_float3 beyond;
    float scaleBottom;
    float hasSecond;   // both layers then share scaleTop
    float secondHasMotion;
    packed_float3 page;
    float zoom;
    packed_float3 sun;   // toward it, in the frame where the globe's middle longitude faces the camera
};

struct Varying { float4 position [[position]]; };

vertex Varying screenTriangle(uint id [[vertex_id]]) {
    float2 p = float2((id << 1) & 2, id & 2);
    return { float4(p * 2.0 - 1.0, 0.0, 1.0) };
}

// Known when the pipeline is made, so each look and scale has a shader without the others' work in it.
constant bool kIsDay [[function_constant(0)]];
constant int kGlobe [[function_constant(1)]];   // 0 city lights, 1 dark land, 2 outlines
constant int kScale [[function_constant(2)]];   // 0 square root, 1 linear, 2 logarithmic, 3 the cube root for layers side by side
constant bool kHasSun [[function_constant(3)]];
constant bool kIsLit = !kIsDay && kGlobe == 0;
constant bool kIsDrawn = kGlobe == 2;
constant bool kIsLogarithmic = kScale == 2;

constant float2 kGrid = float2(1152.0, 721.0);
constant float kDistance = 6.0;   // camera distance in Earth radii

// Catmull-Rom passes through every model value; bilinear shows the 17-mile grid as diamonds.
// Contrast above 0 also removes that share of a cubic B-spline blur of the same 4 by 4 values, for blended fields.
// T weighs the texels. Half precision is enough on the root scales, not on the linear and logarithmic ones.
template <typename T>
static float sampleField(texture2d<half> field, float2 cell, float contrast, float soft) {
    constexpr sampler s(filter::linear, s_address::repeat, t_address::clamp_to_edge);
    float2 base = floor(cell - 0.5) + 0.5;
    float2 f = cell - base;
    // Each weight is Catmull-Rom's times (1 + c), less c times the spline's, gathered by powers of f.
    float c = contrast;
    float2 w0 = f * (f * (f * (-0.5 - c / 3.0) + (1.0 + 0.5 * c)) - 0.5) - c / 6.0;
    float2 w1 = f * f * (f * (1.5 + c) - (2.5 + 1.5 * c)) + (1.0 + c / 3.0);
    float2 w3 = f * f * (f * (0.5 + c / 3.0) - 0.5 * (1.0 + c));
    float2 w2 = 1.0 - w0 - w1 - w3;
    // Four gathers read the 16 texels themselves, so the weights are exact and there are 4 fetches, not 9.
    // Gather returns (left, below), (right, below), (right, above), (left, above), "below" being the later row.
    float2 lo = (base - 0.5) / kGrid, hi = (base + 1.5) / kGrid;
    using T4 = vec<T, 4>;
    T4 nw = T4(field.gather(s, lo)), ne = T4(field.gather(s, float2(hi.x, lo.y)));
    T4 sw = T4(field.gather(s, float2(lo.x, hi.y))), se = T4(field.gather(s, hi));
    // Soft is for the logarithmic scale: on a logarithm that bends at that value a downpour is a gentle hill, not a spike.
    if (kIsLogarithmic) {
        nw = T4(log(1.0 + float4(nw) / soft)); ne = T4(log(1.0 + float4(ne) / soft));
        sw = T4(log(1.0 + float4(sw) / soft)); se = T4(log(1.0 + float4(se) / soft));
    }
    T4 wx = T4(w0.x, w1.x, w2.x, w3.x), wy = T4(w0.y, w1.y, w2.y, w3.y);
    T4 rows = T4(dot(T4(nw.wz, ne.wz), wx), dot(T4(nw.xy, ne.xy), wx), dot(T4(sw.wz, se.wz), wx), dot(T4(sw.xy, se.xy), wx));
    float sum = dot(rows, wy);
    // What is left of the curve's dip beside a peak stays within the four values around.
    if (kIsLogarithmic) {
        float4 around = float4(nw.y, ne.x, sw.z, se.w);
        sum = clamp(sum, min(min(around.x, around.y), min(around.z, around.w)), max(max(around.x, around.y), max(around.z, around.w)));
        sum = (exp(sum) - 1.0) * soft;
    }
    return max(sum, 0.0);
}

// Averages a few taps where many grid cells fall on one pixel, near the edge and the pole. One tap would shimmer.
static float saltDepth(texture2d<half> a, texture2d<half> b, texture2d<float> motion, texture2d<float> before,
                       texture2d<float> after, constant Uniforms &u, float hasMotion, float2 cell, float2 across) {
    constexpr sampler ms(filter::linear, s_address::repeat, t_address::clamp_to_edge);
    // The path leaves and reaches each field at the average speed of the intervals on both sides, so it never turns sharply.
    float s = u.mix, e = 1.0 - s;
    float whole = s * s * (3.0 - 2.0 * s), leave = 0.5 * s * e * e, reach = -0.5 * s * s * e;
    // Mostly eased, so growth and decay barely switch rate at a field. Fully eased, they would pulse within each interval.
    float blend = mix(s, whole, 0.75);
    // Two fields never line up exactly, so their blend loses fine contrast and the picture would soften and snap back at
    // every field. This gives back over half of what is lost: nothing at mix 0 and 1, most halfway.
    float contrast = 0.8 * blend * (1.0 - blend);
    int taps = clamp(int(ceil(length(across) * 1.5)), 1, 6);
    float sum = 0.0;
    // Slide both real fields along the estimated path. At mix 0 and 1 this is exactly NASA's field.
    // Movement hardly changes over one pixel, so it is read once for all its taps.
    float2 at = (float2((cell.x - 0.5) * 0.5, (cell.y - 0.5) * 0.5) + 0.5) / float2(576.0, 361.0);
    float2 full = hasMotion * motion.sample(ms, at, level(0)).rg;
    float2 last = hasMotion * before.sample(ms, at, level(0)).rg, next = hasMotion * after.sample(ms, at, level(0)).rg;
    float2 moved = whole * full + leave * (last + full) + reach * (full + next);
    // Summed from its own small parts. As full - moved, rounding at mix 1 shifted the lookup by a hair.
    float2 remain = e * e * (1.0 + 2.0 * s) * full - leave * (last + full) - reach * (full + next);
    for (int i = 0; i < taps; ++i) {
        float2 c = cell + across * ((float(i) + 0.5) / float(taps) - 0.5);
        float2 from = c - moved, to = c + remain;
        sum += kScale == 1 || kIsLogarithmic
            ? mix(sampleField<float>(a, from, contrast, u.scaleBottom), sampleField<float>(b, to, contrast, u.scaleBottom), blend)
            : mix(sampleField<half>(a, from, contrast, u.scaleBottom), sampleField<half>(b, to, contrast, u.scaleBottom), blend);
    }
    return sum / float(taps);
}

#if CLOSE
// How much the whole globe would face the camera there, for the shade and the rim of the disc. The closer view keeps them.
static float discFacing(float2 q) {
    float3 ray = normalize(float3(q * kDistance / sqrt(kDistance * kDistance - 1.0), -kDistance));
    float b = kDistance * ray.z;
    return saturate(sqrt(max(b * b - kDistance * kDistance + 1.0, 0.0)));
}
#endif

// How strongly the air glows at the edge of the disc: bright where the sun is up over the ground there, almost gone where it is night.
static float sunOnEdge(float2 toward, constant Uniforms &u) {
    float2 q = toward * 0.9999;
#if CLOSE
    q /= u.zoom;
#endif
    float3 ray = normalize(float3(q * kDistance / sqrt(kDistance * kDistance - 1.0), -kDistance));
    float b = kDistance * ray.z, cl = cos(u.latitude), sl = sin(u.latitude);
    float3 n = float3(0, 0, kDistance) + ray * (-b - sqrt(max(b * b - kDistance * kDistance + 1.0, 0.0)));
    return mix(0.05, 1.0, smoothstep(-0.25, 0.30, dot(float3(n.x, n.y * cl + n.z * sl, n.z * cl - n.y * sl), float3(u.sun))));
}

// The blue light of Black Marble's ground with the city lights taken out. Its land is blue and its lights are warm, so red tells how
// much of the blue is theirs. In the middle of a city nothing of the ground is left, and it is filled in from the country around.
static float groundUnderLights(float3 texel) { return (texel.b - 0.7 * texel.r) / 0.75; }

// Pixels from the shore, where the land map crosses one half. Read a texel or more apart, so the map's own steps do not show in the line.
static float shoreDistance(texture2d<float> land, float2 uv, float2 dx, float2 dy) {
    constexpr sampler s(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge);
    float2 size = float2(land.get_width(), land.get_height());
    float reach = clamp(1.0 / max(max(length(dx * size), length(dy * size)), 1e-4), 1.0, 8.0);
    float2 x = dx * reach, y = dy * reach;
    gradient2d g(dx, dy);
    float left = land.sample(s, uv - x, g).r, right = land.sample(s, uv + x, g).r, below = land.sample(s, uv - y, g).r, above = land.sample(s, uv + y, g).r;
    float middle = (2.0 * land.sample(s, uv, g).r + left + right + below + above) / 6.0;
    return abs(middle - 0.5) * 2.0 * reach / max(length(float2(right - left, above - below)), 0.2);
}

// A fixed half-step of noise hides banding in the dark gradients.
static float4 encodeColor(float3 color, float noise, float colorStep) {
    float3 encoded = select(1.055 * pow(max(color, 0.0), 1.0 / 2.4) - 0.055, color * 12.92, color <= 0.0031308);
    return float4(encoded + noise * colorStep, 1.0);
}

fragment float4 globe(Varying in [[stage_in]],
                      constant Uniforms &u [[buffer(0)]],
                      texture2d<float> earth [[texture(0)]],
                      texture2d<half> fieldA [[texture(1)]],
                      texture2d<half> fieldB [[texture(2)]],
                      texture2d<float> ramp [[texture(3)]],
                      texture2d<float> motion [[texture(4)]],
                      texture2d<float> before [[texture(5)]],
                      texture2d<float> after [[texture(6)]],
                      texture2d<half> secondA [[texture(7)]],
                      texture2d<half> secondB [[texture(8)]],
                      texture2d<float> secondRamp [[texture(9)]],
                      texture2d<float> secondMotion [[texture(10)]],
                      texture2d<float> secondBefore [[texture(11)]],
                      texture2d<float> secondAfter [[texture(12)]],
                      texture2d<float> land [[texture(13)]]) {
    float2 p = (in.position.xy - u.center) / u.radius;
    p.y = -p.y;
    float r = length(p);

    // Rim light favors the upper left, like a sun just behind that edge.
    float usual = 0.55 + 0.45 * dot(p / max(r, 1e-4), normalize(float2(-0.6, 0.8)));
    float side = kHasSun ? sunOnEdge(p / max(r, 1e-4), u) : usual;
    float3 air = float3(0.10, 0.34, 0.95);
    float above = max(r - 1.0, 0.0);
    float3 glow = air * side * (0.26 * exp(-above * 60.0) + 0.030 * exp(-above * 12.0));
    // Where the sun is up the air is wider and brighter, which tells day from night when a layer covers the whole globe.
    if (kHasSun) glow += float3(0.16, 0.42, 0.95) * side * side * 0.32 * exp(-above * 28.0) * (1.0 - smoothstep(1.01, 1.07, r));
    // The glow ends inside the drawn square, so the square's edge never shows.
    glow *= 1.0 - smoothstep(1.06, 1.24, r);
    float3 color = float3(u.page) + glow;
    // On a light page the air is a soft blue shade, not a light.
    if (kIsDay) color = mix(float3(u.page), float3(0.30, 0.52, 0.78), 0.55 * exp(-above * 45.0) * (1.0 - smoothstep(1.06, 1.24, r)));

    float edge = 1.0 / u.radius;
    float coverage = 1.0 - smoothstep(1.0 - edge, 1.0 + edge, r);
    float noise = fract(52.9829189 * fract(dot(in.position.xy, float2(0.06711056, 0.00583715)))) - 0.5;
    // No pixel of this quad touches the globe: only the glow is left.
    if (r > 1.0 + 3.0 * edge) return encodeColor(color, noise, u.colorStep);

    // Derivatives need every pixel of a quad to run this, so clamp to the disc instead of branching.
    float2 q = p * min(1.0, 0.9999 / max(r, 1e-4));
#if CLOSE
    float shown = discFacing(q);
    q /= u.zoom;
#endif
    float3 ray = normalize(float3(q * kDistance / sqrt(kDistance * kDistance - 1.0), -kDistance));
    float b = kDistance * ray.z;
    float3 n = float3(0, 0, kDistance) + ray * (-b - sqrt(max(b * b - kDistance * kDistance + 1.0, 0.0)));
#if CLOSE
    float facing = shown;
#else
    float facing = saturate(dot(n, -ray));
#endif

    float cl = cos(u.latitude), sl = sin(u.latitude);
    float3 g = float3(n.x, n.y * cl + n.z * sl, n.z * cl - n.y * sl);
    float lat = asin(clamp(g.y, -1.0, 1.0));
    float lon = atan2(g.x, g.z) + u.longitude;

    float2 uv = float2(lon / (2.0 * M_PI_F) + 0.5, 0.5 - lat / M_PI_F);
    float2 dx = dfdx(uv), dy = dfdy(uv);
    dx.x -= round(dx.x);
    dy.x -= round(dy.x);
    constexpr sampler es(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge, max_anisotropy(8));
    // Four taps to a pixel. Black Marble has about a texel to each, so with one the lights twinkle as they turn.
    // Half precision is plenty for color. Positions stay float.
    half3 lights = 0.0h;
    float3 plain = 0.0;
    for (int i = 0; i < 4 && kIsLit; ++i) {
        float2 o = float2(i & 1, i >> 1) * 0.5 - 0.25;
        float2 at = uv + dx * o.x + dy * o.y;
#if CLOSE
        // Where a texel covers several pixels the taps also spread across it, or its square would show.
        at += o * 1.4 * (1.0 - 1.0 / u.zoom) / float2(earth.get_width(), earth.get_height());
#endif
        half3 texel = half3(earth.sample(es, at, gradient2d(dx * 0.5, dy * 0.5)).rgb);
        if (kHasSun) plain += 0.25 * float3(texel);
        // Black Marble tints dark land violet. Cool it toward the ocean's navy and leave the lights alone.
        half bright = dot(texel, half3(0.2126h, 0.7152h, 0.0722h));
        half lit = smoothstep(0.035h, 0.16h, bright);
        texel = mix(bright * half3(0.55h, 0.95h, 1.90h), texel, max(lit, 0.08h));
        lights += 0.25h * (texel * mix(1.5h, 1.9h, lit) + half3(0.0008h, 0.0020h, 0.0056h));
    }
#if CLOSE
    // A large city fills many pixels here and would be one white patch, so its brightest parts are eased to keep their shape.
    lights /= 1.0h + max3(lights.r, lights.g, lights.b) * half(1.0 - 1.0 / u.zoom);
#endif
    float3 surface = float3(lights) * mix(0.35, 1.0, smoothstep(0.0, 0.55, facing));

    // Black Marble's Antarctica is a flat pale fill. Dim it so it does not outshine the salt.
    surface = mix(float3(0.0035, 0.0060, 0.0130) * smoothstep(0.0, 0.5, facing), surface, smoothstep(-1.12, -1.02, lat) * 0.88 + 0.12);

    if (kIsDay) {
        float ground = land.sample(es, uv, gradient2d(dx, dy)).r;
        surface = mix(float3(0.604, 0.767, 0.847), kIsDrawn ? float3(0.68, 0.81, 0.87) : float3(0.805, 0.800, 0.785), smoothstep(0.35, 0.65, ground));
    } else if (!kIsLit) {
        float ground = land.sample(es, uv, gradient2d(dx, dy)).r;
        surface = mix(float3(0.0014, 0.0046, 0.0112), kIsDrawn ? float3(0.0018, 0.0056, 0.0130) : float3(0.0150, 0.0200, 0.0340), smoothstep(0.35, 0.65, ground));
        surface *= mix(0.35, 1.0, smoothstep(0.0, 0.55, facing));
    }

    // Twilight runs from a sun 12 degrees below the horizon to 6 above. Both sides are the same ground, without the city lights by day
    // and darker by night, which leaves the day side about as dark as the globe without a sun. Any brighter, and faint data would fade into it.
    float daylight = 0.0;
    if (kHasSun) {
        daylight = smoothstep(-0.21, 0.10, dot(g, float3(u.sun)));
        float ground = smoothstep(0.35, 0.65, land.sample(es, uv, gradient2d(dx, dy)).r);
        float height = kIsDrawn ? 0.0 : 0.019, lamps = 0.0;   // the land's luminance by day
        if (kIsLit) {
            float warmth = plain.r - plain.b / 2.8;
            float around = clamp(groundUnderLights(earth.sample(es, uv, level(log2(float(earth.get_width())) - 8.0)).rgb), 0.0, 0.05);
            float blue = mix(clamp(groundUnderLights(plain), 0.0, 0.05), around, smoothstep(0.01, 0.06, warmth));
            height = clamp(0.0019 + 0.6 * blue, 0.0105, 0.019);
            // The picture's Antarctica is flat and pale, and is dimmed here as it is above.
            height = mix(0.0105, height, smoothstep(-1.12, -1.02, lat));
            lamps = smoothstep(0.0, 0.012, warmth);
        }
        float round = mix(0.35, 1.0, smoothstep(0.0, 0.55, facing));
        float3 day = mix(float3(0.0026, 0.0054, 0.0114), kIsDrawn ? float3(0.0032, 0.0066, 0.0136) : height * float3(1.05, 1.00, 0.86), ground) * round;
        float3 night = mix(float3(0.0007, 0.0021, 0.0060), kIsDrawn ? float3(0.0009, 0.0026, 0.0070) : height * float3(0.21, 0.31, 0.60), ground) * round;
        surface = mix(mix(night, surface, lamps), day, daylight);
    }

    float haze = 0.0;
    if (u.hasSalt > 0.5) {
        float2 cell = float2((lon / (2.0 * M_PI_F) + 0.5) * 1152.0 + 0.5, (lat / M_PI_F + 0.5) * 720.0 + 0.5);
        cell.x -= 1152.0 * floor(cell.x / 1152.0);
        float2 cx = dx * float2(1152.0, -720.0), cy = dy * float2(1152.0, -720.0);
        float2 across = dot(cx, cx) > dot(cy, cy) ? cx : cy;
        float depth = saltDepth(fieldA, fieldB, motion, before, after, u, u.hasMotion, cell, across);
        float along = saturate((depth - u.scaleBottom) / (u.scaleTop - u.scaleBottom));
        float t = kScale == 3 ? pow(along, 1.0 / 3.0) : kIsLogarithmic ? saturate(log(max(depth, u.scaleBottom) / u.scaleBottom) / log(u.scaleTop / u.scaleBottom)) : kScale == 1 ? along : sqrt(along);
        constexpr sampler rs(filter::linear, address::clamp_to_edge);
        float4 salt = ramp.sample(rs, float2((t * 511.0 + 0.5) / 512.0, 0.5), level(0));
        float cover = salt.a * u.saltOpacity;
        // Above the scale's top the hue holds and brightness eases up, so the strongest salt keeps its shape.
        float over = 1.0 - exp(-max(depth - u.scaleTop, 0.0) * u.beyondRate);
        float3 body = mix(salt.rgb, float3(u.beyond), over * 0.85);
        if (u.hasSecond > 0.5) {
            // Neither layer is on top: coverage combines as if they were independent. Color is their average by coverage and by place on
            // the shared scale, so that a little of one does not recolor a lot of the other, and equal amounts count the same.
            float otherDepth = saltDepth(secondA, secondB, secondMotion, secondBefore, secondAfter, u, u.secondHasMotion, cell, across);
            float otherT = pow(saturate(otherDepth / u.scaleTop), 1.0 / 3.0);
            float4 other = secondRamp.sample(rs, float2((otherT * 511.0 + 0.5) / 512.0, 0.5), level(0));
            float mine = salt.a * t * t, theirs = other.a * otherT * otherT;
            body = mine + theirs > 0.0 ? (body * mine + other.rgb * theirs) / (mine + theirs) : body;
            cover = (1.0 - (1.0 - salt.a) * (1.0 - other.a)) * u.saltOpacity;
        }
        surface = mix(surface, body, cover);
        haze = cover;
        if (!kIsDay && !kIsDrawn) {
            // Only under color, and nearly whole from where that starts to hide the land. About two pixels wide on a 1200-pixel globe.
            float width = max(u.radius * 0.0016, 0.8);
            // Meridians meet at the poles, where a pixel spans so many of them that the map would be read at a size that mixes in land or sea
            // a long way off. Past 86 degrees there is no shore, only sea in the north and land in the south, so there it is read closer.
            float2 closer = float2(pow(min(cos(lat) / 0.069756, 1.0), 2.0), 1.0);
            float line = 1.0 - smoothstep(width * 0.6, width * 0.6 + 1.2, shoreDistance(land, uv, dx * closer, dy * closer));
            surface *= 1.0 - 0.88 * (1.0 - exp(-40.0 * cover * cover)) * line * smoothstep(0.1, 0.4, facing);
        }
    }

    if (kIsDay) {
        // No lamps by day. Thin shores everywhere, and a soft shade that rounds the globe.
        float shore = land.sample(es, uv, gradient2d(dx, dy)).r;
        float line = 1.0 - smoothstep(0.5, 1.4, abs(shore - 0.5) / max(fwidth(shore), 1e-4));
        surface = mix(surface, float3(0.010, 0.030, 0.090), (kIsDrawn ? 0.75 : 0.60) * line * smoothstep(0.1, 0.4, facing));
        surface *= mix(0.72, 1.0, smoothstep(0.0, 0.62, facing)) * (1.0 + 0.06 * dot(p, normalize(float2(-0.6, 0.8))));
        surface = mix(surface, float3(0.45, 0.66, 0.90), 0.55 * pow(1.0 - facing, 4.0));
        return encodeColor(mix(color, surface, coverage), noise, u.colorStep);
    }

    if (kIsDrawn) {
        // Shores drawn in light, over the data.
        float shore = land.sample(es, uv, gradient2d(dx, dy)).r;
        float line = 1.0 - smoothstep(0.5, 1.5, abs(shore - 0.5) / max(fwidth(shore), 1e-4));
        surface += float3(0.16, 0.50, 0.72) * 0.85 * line * smoothstep(0.02, 0.35, facing);
    }

    // Lights bloom a little in clear air and more under salt haze.
    if (kIsLit) {
#if CLOSE
    // As wide on the screen as on the whole globe, but never as sharp as the lights themselves.
    float3 near = earth.sample(es, uv, level(max(2.0 - log2(u.zoom), 1.0))).rgb, wide = earth.sample(es, uv, level(max(3.5 - log2(u.zoom), 1.5))).rgb;
#else
    float3 near = earth.sample(es, uv, level(2.0)).rgb, wide = earth.sample(es, uv, level(3.5)).rgb;
#endif
    float warm = max(near.r - near.b * 1.05, 0.0) + max(wide.r - wide.b * 1.05, 0.0);
    if (kHasSun) warm *= 1.0 - daylight;
    surface += float3(1.0, 0.70, 0.38) * warm * mix(0.45, 0.8, haze) * smoothstep(0.0, 0.4, facing);
    }

    float rim = pow(1.0 - facing, 5.0);
    // Over color it stays as it is without a sun, but for the outermost edge.
    if (kHasSun) side = mix(side, usual, smoothstep(0.0, 0.4, haze) * (1.0 - smoothstep(0.985, 1.0, r)));
    surface += air * side * rim * 0.34;
    color = mix(color, surface, coverage);

    return encodeColor(color, noise, u.colorStep);
}

struct Lines {
    float2 size;    // of the drawing, in pixels
    float width;    // of a line, in pixels
    float4 color;   // straight-alpha sRGB
};

struct Border {
    float4 position [[position]];
    float across [[center_no_perspective]];   // pixels from the middle of the line
    float facing [[center_no_perspective]];
};

// Where a point stands in pixels, the reverse of what the globe above does for a pixel, and how much it faces the camera.
static float3 onScreen(short2 point, constant Uniforms &u) {
    float2 at = float2(point) / 180.0 * (M_PI_F / 180.0) - float2(u.longitude, 0.0);
    float3 g = float3(cos(at.y) * sin(at.x), sin(at.y), cos(at.y) * cos(at.x));
    float cl = cos(u.latitude), sl = sin(u.latitude);
    float3 n = float3(g.x, g.y * cl - g.z * sl, g.y * sl + g.z * cl);
    float2 p = n.xy * sqrt(kDistance * kDistance - 1.0) / (kDistance - n.z);
#if CLOSE
    p *= u.zoom;
#endif
    return float3(u.center + u.radius * float2(p.x, -p.y), dot(n, normalize(float3(0, 0, kDistance) - n)));
}

static float2 direction(float2 from, float2 to, float2 otherwise) {
    float2 d = to - from;
    return dot(d, d) > 1e-6 ? normalize(d) : otherwise;
}

// One segment as a quad. Neighbors share the two corners at their joint, so a line has no gaps.
vertex Border borderQuad(uint corner [[vertex_id]], uint i [[instance_id]], constant Uniforms &u [[buffer(0)]],
                         constant Lines &lines [[buffer(1)]], const device short2 *points [[buffer(2)]]) {
    constexpr short gap = -32768;
    Border out = { float4(0, 0, 0, 1), 0, 0 };
    if (points[i].x == gap || points[i + 1].x == gap) return out;
    float3 a = onScreen(points[i], u), b = onScreen(points[i + 1], u);
    if (min(a.z, b.z) <= 0.0) return out;
    bool isEnd = corner > 1;
    float3 here = isEnd ? b : a;
    short2 next = points[isEnd ? i + 2 : i - 1];
    float2 along = direction(a.xy, b.xy, float2(1, 0)), other = along;
    if (next.x != gap) other = isEnd ? direction(b.xy, onScreen(next, u).xy, along) : direction(onScreen(next, u).xy, a.xy, along);
    float2 middle = direction(float2(0), along + other, along);
    float side = corner & 1 ? 1.0 : -1.0, reach = lines.width * 0.5 + 0.5;
    // A sharp turn would make a long spike.
    float2 at = here.xy + float2(-middle.y, middle.x) * side * reach / max(dot(middle, along), 0.5);
    out.position = float4((at / lines.size * 2.0 - 1.0) * float2(1, -1), 0, 1);
    out.across = side * reach;
    out.facing = here.z;
    return out;
}

struct Drawn {
    float4 color [[color(0)]];
    float covered [[color(1)]];
};

// Adds only what the lines drawn before left uncovered, so a joint or a crossing is no stronger than a line.
fragment Drawn borderLine(Border in [[stage_in]], constant Uniforms &u [[buffer(0)]], constant Lines &lines [[buffer(1)]], float before [[color(1)]]) {
#if CLOSE
    float2 p = (in.position.xy - u.center) / u.radius;
    in.facing = min(in.facing, dot(p, p) < 1.0 ? discFacing(p) : 0.0);
#endif
    float edge = abs(in.across) - lines.width * 0.5;
    float now = max(before, (1.0 - smoothstep(-0.5, 0.5, edge)) * smoothstep(0.05, 0.45, in.facing));
    return { float4(lines.color.rgb, lines.color.a * (now - before) / (1.0 - lines.color.a * before)), now };
}
)MSL";

// The glass over another window. Apart from the globe's shaders, so that theirs stay as they are.
inline constexpr const char *kGlassSource = R"MSL(
#include <metal_stdlib>
using namespace metal;

struct Glass {
    float2 origin, size, screen, lamp;
    float corner, strength, isDay, pixels;   // pixels to a point
    float4 page;
};

struct Varying { float4 position [[position]]; };

vertex Varying paneTriangle(uint id [[vertex_id]]) {
    float2 p = float2((id << 1) & 2, id & 2);
    return { float4(p * 2.0 - 1.0, 0.0, 1.0) };
}

constexpr sampler soft(filter::linear, mip_filter::linear, address::clamp_to_edge);

static float noise(float2 p) { return fract(52.9829189 * fract(dot(p, float2(0.06711056, 0.00583715)))); }

fragment float4 pane(Varying in [[stage_in]], constant Glass &u [[buffer(0)]], texture2d<float> scene [[texture(0)]]) {
    float2 p = in.position.xy / u.pixels, half_ = u.size * 0.5, q = p - half_;
    // How far in from the edge of a rounded window, and which way is out.
    float2 a = abs(q) - half_ + u.corner;
    float inside = u.corner - length(max(a, 0.0)) - min(max(a.x, a.y), 0.0);
    if (inside < -0.5) return 0.0;
    float2 out = (a.x > 0.0 && a.y > 0.0 ? normalize(a) : a.x > a.y ? float2(1, 0) : float2(0, 1)) * sign(q);

    // The rim is a lens: it gathers light from a little farther in, and parts the colors. A bend of more than half its width would fold the picture over.
    float k = saturate(1.0 - inside / 16.0), bend = k * k * 7.0;
    float2 at = u.origin + p;
    float3 c;
    for (int j = 0; j < 3; j++) c[j] = scene.sample(soft, (at - out * bend * (1.0 + 0.3 * float(j - 1))) / u.screen, level(0.0))[j];
    // Words over the storms hide their shapes, so they stand out from what is around them, 4 and 32 points wide, more than they do on the desktop.
    float sharp = log2(u.pixels);
    float3 near = scene.sample(soft, at / u.screen, level(2.0 + sharp)).rgb, far = scene.sample(soft, at / u.screen, level(5.0 + sharp)).rgb;
    // All three colors by the same share, so that a value keeps its hue, and none goes out beside a bright one.
    float now = dot(c, 1.0 / 3.0), push = 0.25 * (now - dot(near, 1.0 / 3.0)) + 0.6 * (now - dot(far, 1.0 / 3.0));
    c *= max(1.0 + (1.0 - k) * push / max(now, 0.01), 0.3);

    float lamp = exp(-length(p - u.lamp) / 170.0), facing = 0.5 + 0.5 * dot(out, normalize(float2(-0.55, -0.83)));
    float line = smoothstep(-0.5, 0.4, inside) * smoothstep(1.9, 0.7, inside);
    float rim = line * (0.2 + 0.6 * pow(facing, 3.0) + 0.25 * pow(1.0 - facing, 4.0) + 0.55 * lamp) + k * k * k * (0.035 + 0.1 * lamp);
    float cover = saturate(inside + 0.5), grain = (noise(in.position.yx + 17.0) - 0.5) / 255.0;
    if (u.isDay > 0.5) {
        // Ink on a light window: white turns to the color, and black takes on a little of its hue. The page itself leaves no tint.
        float3 ink = mix(float3(1.0), saturate(c / u.page.rgb), u.strength);
        ink = mix(float3(1.0), saturate(ink * (1.0 - 0.3 * rim) + grain), cover);
        float least = min(ink.r, min(ink.g, ink.b));
        return float4(ink - least, 1.0 - least);
    }
    // Light on a dark window, added to what is there, so words only get brighter. macOS leaves out a pixel whose alpha is 0, whatever its color.
    float most = max(c.r, max(c.g, c.b));
    c *= u.strength / (1.0 + 0.55 * most);
    c = saturate((c + rim * float3(0.8, 0.9, 1.0)) * cover + grain * cover);
    return float4(c, cover / 255.0);
}
)MSL";
