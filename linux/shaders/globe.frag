#version 440
#extension GL_GOOGLE_include_directive : require
#include "globe_uniforms.glsl"

// Port of Shaders.hpp. Known when it is compiled, so each look and scale has a shader without the others' work in it:
// DAY 0 or 1. GLOBE 0 city lights, 1 dark land, 2 outlines.
// SCALE 0 square root, 1 linear, 2 logarithmic, 3 the cube root for layers side by side.
// SUN 0 or 1, lit from one side. Only without DAY.
#define IS_LIT (DAY == 0 && GLOBE == 0)
#define IS_DRAWN (GLOBE == 2)

layout(location = 0) in vec2 pixel;
layout(location = 0) out vec4 result;

layout(binding = 1) uniform sampler2D earth;
layout(binding = 2) uniform sampler2D land;
layout(binding = 3) uniform sampler2D lines;
layout(binding = 4) uniform sampler2D fieldA;
layout(binding = 5) uniform sampler2D fieldB;
layout(binding = 6) uniform sampler2D ramp;
layout(binding = 7) uniform sampler2D motion;
layout(binding = 8) uniform sampler2D before;
layout(binding = 9) uniform sampler2D after;
layout(binding = 10) uniform sampler2D secondA;
layout(binding = 11) uniform sampler2D secondB;
layout(binding = 12) uniform sampler2D secondRamp;
layout(binding = 13) uniform sampler2D secondMotion;
layout(binding = 14) uniform sampler2D secondBefore;
layout(binding = 15) uniform sampler2D secondAfter;

const vec2 kGrid = vec2(1152.0, 721.0);

float saturate(float x) { return clamp(x, 0.0, 1.0); }

// Qt's samplers have no anisotropy, so this is what one with 8 does: taps along the longer side of the pixel's footprint,
// each as wide as the shorter side.
vec3 sampleWide(sampler2D t, vec2 uv, vec2 dx, vec2 dy) {
    vec2 size = vec2(textureSize(t, 0));
    float lx = length(dx * size), ly = length(dy * size);
    vec2 along = lx > ly ? dx : dy;
    float longer = max(max(lx, ly), 1e-6), shorter = max(min(lx, ly), 1e-6);
    int taps = int(clamp(ceil(longer / shorter), 1.0, 8.0));
    float level = log2(longer / float(taps));
    vec3 sum = vec3(0.0);
    for (int i = 0; i < taps; ++i) sum += textureLod(t, uv + along * ((float(i) + 0.5) / float(taps) - 0.5), level).rgb;
    return sum / float(taps);
}

// Catmull-Rom passes through every model value; bilinear shows the 17-mile grid as diamonds.
// Contrast above 0 also removes that share of a cubic B-spline blur of the same 4 by 4 values, for blended fields.
float sampleField(sampler2D field, vec2 cell, float contrast) {
    vec2 base = floor(cell - 0.5) + 0.5;
    vec2 f = cell - base;
    // Each weight is Catmull-Rom's times (1 + c), less c times the spline's, gathered by powers of f.
    float c = contrast;
    vec2 w0 = f * (f * (f * (-0.5 - c / 3.0) + (1.0 + 0.5 * c)) - 0.5) - c / 6.0;
    vec2 w1 = f * f * (f * (1.5 + c) - (2.5 + 1.5 * c)) + (1.0 + c / 3.0);
    vec2 w3 = f * f * (f * (0.5 + c / 3.0) - 0.5 * (1.0 + c));
    vec2 w2 = 1.0 - w0 - w1 - w3;
    // Four gathers read the 16 texels themselves, so the weights are exact and there are 4 fetches, not 9.
    // Gather returns (left, below), (right, below), (right, above), (left, above), "below" being the later row.
    vec2 lo = (base - 0.5) / kGrid, hi = (base + 1.5) / kGrid;
    vec4 nw = textureGather(field, lo), ne = textureGather(field, vec2(hi.x, lo.y));
    vec4 sw = textureGather(field, vec2(lo.x, hi.y)), se = textureGather(field, hi);
#if SCALE == 2
    // On a logarithm that bends at the scale's bottom a downpour is a gentle hill, not a spike.
    nw = log(1.0 + nw / scaleBottom); ne = log(1.0 + ne / scaleBottom);
    sw = log(1.0 + sw / scaleBottom); se = log(1.0 + se / scaleBottom);
#endif
    vec4 wx = vec4(w0.x, w1.x, w2.x, w3.x), wy = vec4(w0.y, w1.y, w2.y, w3.y);
    vec4 rows = vec4(dot(vec4(nw.wz, ne.wz), wx), dot(vec4(nw.xy, ne.xy), wx), dot(vec4(sw.wz, se.wz), wx), dot(vec4(sw.xy, se.xy), wx));
    float sum = dot(rows, wy);
#if SCALE == 2
    // What is left of the curve's dip beside a peak stays within the four values around.
    vec4 around = vec4(nw.y, ne.x, sw.z, se.w);
    sum = clamp(sum, min(min(around.x, around.y), min(around.z, around.w)), max(max(around.x, around.y), max(around.z, around.w)));
    sum = (exp(sum) - 1.0) * scaleBottom;
#endif
    return max(sum, 0.0);
}

// Averages a few taps where many grid cells fall on one pixel, near the edge and the pole. One tap would shimmer.
float saltDepth(sampler2D a, sampler2D b, sampler2D motion, sampler2D before, sampler2D after, float hasMotion, vec2 cell, vec2 across) {
    // The path leaves and reaches each field at the average speed of the intervals on both sides, so it never turns sharply.
    float s = between, e = 1.0 - s;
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
    vec2 at = ((cell - 0.5) * 0.5 + 0.5) / vec2(576.0, 361.0);
    vec2 full = hasMotion * textureLod(motion, at, 0.0).rg;
    vec2 last = hasMotion * textureLod(before, at, 0.0).rg, next = hasMotion * textureLod(after, at, 0.0).rg;
    vec2 moved = whole * full + leave * (last + full) + reach * (full + next);
    // Summed from its own small parts. As full - moved, rounding at mix 1 shifted the lookup by a hair.
    vec2 remain = e * e * (1.0 + 2.0 * s) * full - leave * (last + full) - reach * (full + next);
    for (int i = 0; i < taps; ++i) {
        vec2 c = cell + across * ((float(i) + 0.5) / float(taps) - 0.5);
        sum += mix(sampleField(a, c - moved, contrast), sampleField(b, c + remain, contrast), blend);
    }
    return sum / float(taps);
}

#if !DAY && !IS_DRAWN
// Pixels from the shore, where the land map crosses one half. Read a texel or more apart, so the map's own steps do not show in the line.
float shoreDistance(vec2 uv, vec2 dx, vec2 dy) {
    vec2 size = vec2(textureSize(land, 0));
    float reach = clamp(1.0 / max(max(length(dx * size), length(dy * size)), 1e-4), 1.0, 8.0);
    vec2 x = dx * reach, y = dy * reach;
    float left = textureGrad(land, uv - x, dx, dy).r, right = textureGrad(land, uv + x, dx, dy).r;
    float below = textureGrad(land, uv - y, dx, dy).r, above = textureGrad(land, uv + y, dx, dy).r;
    float middle = (2.0 * textureGrad(land, uv, dx, dy).r + left + right + below + above) / 6.0;
    return abs(middle - 0.5) * 2.0 * reach / max(length(vec2(right - left, above - below)), 0.2);
}
#endif

#if SUN
// How strongly the air glows at the edge of the disc: bright where the sun is up over the ground there, almost gone where it is night.
float sunOnEdge(vec2 toward) {
    vec2 q = toward * 0.9999 / zoom;
    vec3 ray = normalize(vec3(q * kDistance / sqrt(kDistance * kDistance - 1.0), -kDistance));
    float b = kDistance * ray.z, cl = cos(latitude), sl = sin(latitude);
    vec3 n = vec3(0.0, 0.0, kDistance) + ray * (-b - sqrt(max(b * b - kDistance * kDistance + 1.0, 0.0)));
    return mix(0.05, 1.0, smoothstep(-0.25, 0.30, dot(vec3(n.x, n.y * cl + n.z * sl, n.z * cl - n.y * sl), sun.xyz)));
}

// The blue light of Black Marble's ground with the city lights taken out. Its land is blue and its lights are warm, so red tells how
// much of the blue is theirs. In the middle of a city nothing of the ground is left, and it is filled in from the country around.
float groundUnderLights(vec3 texel) { return (texel.b - 0.7 * texel.r) / 0.75; }
#endif

// The color as the screen takes it, with the borders over the globe. A fixed half-step of noise hides banding in the dark gradients.
vec4 encodeColor(vec3 color, float noise, float covered) {
    vec3 encoded = mix(1.055 * pow(max(color, 0.0), vec3(1.0 / 2.4)) - 0.055, color * 12.92, lessThanEqual(color, vec3(0.0031308)));
    return vec4(mix(encoded, lineColor.rgb, lineColor.a * covered) + noise * colorStep, 1.0) * page.a;
}

void main() {
    // The middle of the pixel. As it comes, pixel differs in its last digits between a still and the desktop, and so would the picture.
    vec2 whole = floor(pixel) + 0.5;
    vec2 p = (whole - center) / radius;
    p.y = -p.y;
    float r = length(p);

    // Rim light favors the upper left, like a sun just behind that edge.
    float usual = 0.55 + 0.45 * dot(p / max(r, 1e-4), normalize(vec2(-0.6, 0.8)));
#if SUN
    float side = sunOnEdge(p / max(r, 1e-4));
#else
    float side = usual;
#endif
    vec3 air = vec3(0.10, 0.34, 0.95);
    float above = max(r - 1.0, 0.0);
    // The glow ends inside the drawn square, so the square's edge never shows.
    float fades = 1.0 - smoothstep(1.06, 1.24, r);
#if DAY
    // On a light page the air is a soft blue shade, not a light.
    vec3 color = mix(page.rgb, vec3(0.30, 0.52, 0.78), 0.55 * exp(-above * 45.0) * fades);
#elif SUN
    // Where the sun is up the air is wider and brighter, which tells day from night when a layer covers the whole globe.
    vec3 glow = air * side * (0.26 * exp(-above * 60.0) + 0.030 * exp(-above * 12.0))
        + vec3(0.16, 0.42, 0.95) * side * side * 0.32 * exp(-above * 28.0) * (1.0 - smoothstep(1.01, 1.07, r));
    vec3 color = page.rgb + glow * fades;
#else
    vec3 color = page.rgb + air * side * (0.26 * exp(-above * 60.0) + 0.030 * exp(-above * 12.0)) * fades;
#endif

    float edge = 1.0 / radius;
    float coverage = 1.0 - smoothstep(1.0 - edge, 1.0 + edge, r);
    float noise = fract(52.9829189 * fract(dot(whole, vec2(0.06711056, 0.00583715)))) - 0.5;
    // No pixel of this quad touches the globe: only the glow is left.
    if (r > 1.0 + 3.0 * edge) {
        result = encodeColor(color, noise, 0.0);
        return;
    }
    float covered = lineColor.a > 0.0 ? texelFetch(lines, ivec2(whole - linesFrom), 0).r : 0.0;

    // Derivatives need every pixel of a quad to run this, so clamp to the disc instead of branching.
    vec2 q = p * min(1.0, 0.9999 / max(r, 1e-4));
    float shown = discFacing(q), closer = 1.0 - 1.0 / zoom;
    q /= zoom;
    vec3 ray = normalize(vec3(q * kDistance / sqrt(kDistance * kDistance - 1.0), -kDistance));
    float b = kDistance * ray.z;
    vec3 n = vec3(0.0, 0.0, kDistance) + ray * (-b - sqrt(max(b * b - kDistance * kDistance + 1.0, 0.0)));
    float facing = zoom > 1.0 ? shown : saturate(dot(n, -ray));

    float cl = cos(latitude), sl = sin(latitude);
    vec3 g = vec3(n.x, n.y * cl + n.z * sl, n.z * cl - n.y * sl);
    float lat = asin(clamp(g.y, -1.0, 1.0));
    float lon = atan(g.x, g.z) + longitude;

    vec2 uv = vec2(lon / (2.0 * kPi) + 0.5, 0.5 - lat / kPi);
    vec2 dx = dFdx(uv), dy = dFdy(uv);
    dx.x -= round(dx.x);
    dy.x -= round(dy.x);

    vec3 surface;
#if IS_LIT
    // Four taps to a pixel. Black Marble has about a texel to each, so with one the lights twinkle as they turn.
    vec3 lights = vec3(0.0);
#if SUN
    vec3 plain = vec3(0.0);
#endif
    for (int i = 0; i < 4; ++i) {
        vec2 o = vec2(i & 1, i >> 1) * 0.5 - 0.25;
        // Where a texel covers several pixels the taps also spread across it, or its square would show.
        vec2 at = uv + dx * o.x + dy * o.y + o * 1.4 * closer / vec2(textureSize(earth, 0));
        vec3 texel = sampleWide(earth, at, dx * 0.5, dy * 0.5);
#if SUN
        plain += 0.25 * texel;
#endif
        // Black Marble tints dark land violet. Cool it toward the ocean's navy and leave the lights alone.
        float bright = dot(texel, vec3(0.2126, 0.7152, 0.0722));
        float lit = smoothstep(0.035, 0.16, bright);
        texel = mix(bright * vec3(0.55, 0.95, 1.90), texel, max(lit, 0.08));
        lights += 0.25 * (texel * mix(1.5, 1.9, lit) + vec3(0.0008, 0.0020, 0.0056));
    }
    // A large city fills many pixels up close and would be one white patch, so its brightest parts are eased to keep their shape.
    lights /= 1.0 + max(max(lights.r, lights.g), lights.b) * closer;
    surface = lights * mix(0.35, 1.0, smoothstep(0.0, 0.55, facing));
    // Black Marble's Antarctica is a flat pale fill. Dim it so it does not outshine the salt.
    surface = mix(vec3(0.0035, 0.0060, 0.0130) * smoothstep(0.0, 0.5, facing), surface, smoothstep(-1.12, -1.02, lat) * 0.88 + 0.12);
#else
    float shore = sampleWide(land, uv, dx, dy).r, shoreWidth = max(fwidth(shore), 1e-4);
    float ground = smoothstep(0.35, 0.65, shore);
#if DAY
    surface = mix(vec3(0.604, 0.767, 0.847), IS_DRAWN ? vec3(0.68, 0.81, 0.87) : vec3(0.805, 0.800, 0.785), ground);
#else
    surface = mix(vec3(0.0014, 0.0046, 0.0112), IS_DRAWN ? vec3(0.0018, 0.0056, 0.0130) : vec3(0.0150, 0.0200, 0.0340), ground);
    surface *= mix(0.35, 1.0, smoothstep(0.0, 0.55, facing));
#endif
#endif

#if SUN
    // Twilight runs from a sun 12 degrees below the horizon to 6 above. Both sides are the same ground, without the city lights by day
    // and darker by night, which leaves the day side about as dark as the globe without a sun. Any brighter, and faint data would fade into it.
    float daylight = smoothstep(-0.21, 0.10, dot(g, sun.xyz));
    {
        float onLand = smoothstep(0.35, 0.65, sampleWide(land, uv, dx, dy).r);
        float height = IS_DRAWN ? 0.0 : 0.019, lamps = 0.0;   // the land's luminance by day
#if IS_LIT
        float warmth = plain.r - plain.b / 2.8;
        float around = clamp(groundUnderLights(textureLod(earth, uv, log2(float(textureSize(earth, 0).x)) - 8.0).rgb), 0.0, 0.05);
        float blue = mix(clamp(groundUnderLights(plain), 0.0, 0.05), around, smoothstep(0.01, 0.06, warmth));
        height = clamp(0.0019 + 0.6 * blue, 0.0105, 0.019);
        // The picture's Antarctica is flat and pale, and is dimmed here as it is above.
        height = mix(0.0105, height, smoothstep(-1.12, -1.02, lat));
        lamps = smoothstep(0.0, 0.012, warmth);
#endif
        float rounding = mix(0.35, 1.0, smoothstep(0.0, 0.55, facing));
        vec3 day = mix(vec3(0.0026, 0.0054, 0.0114), IS_DRAWN ? vec3(0.0032, 0.0066, 0.0136) : height * vec3(1.05, 1.00, 0.86), onLand) * rounding;
        vec3 night = mix(vec3(0.0007, 0.0021, 0.0060), IS_DRAWN ? vec3(0.0009, 0.0026, 0.0070) : height * vec3(0.21, 0.31, 0.60), onLand) * rounding;
        surface = mix(mix(night, surface, lamps), day, daylight);
    }
#endif

    float haze = 0.0;
    if (hasSalt > 0.5) {
        vec2 cell = vec2((lon / (2.0 * kPi) + 0.5) * 1152.0 + 0.5, (lat / kPi + 0.5) * 720.0 + 0.5);
        cell.x -= 1152.0 * floor(cell.x / 1152.0);
        vec2 cx = dx * vec2(1152.0, -720.0), cy = dy * vec2(1152.0, -720.0);
        vec2 across = dot(cx, cx) > dot(cy, cy) ? cx : cy;
        float depth = saltDepth(fieldA, fieldB, motion, before, after, hasMotion, cell, across);
        float along = saturate((depth - scaleBottom) / (scaleTop - scaleBottom));
#if SCALE == 3
        float t = pow(along, 1.0 / 3.0);
#elif SCALE == 2
        float t = saturate(log(max(depth, scaleBottom) / scaleBottom) / log(scaleTop / scaleBottom));
#elif SCALE == 1
        float t = along;
#else
        float t = sqrt(along);
#endif
        vec4 salt = textureLod(ramp, vec2((t * 511.0 + 0.5) / 512.0, 0.5), 0.0);
        float cover = salt.a * saltOpacity;
        // Above the scale's top the hue holds and brightness eases up, so the strongest salt keeps its shape.
        float over = 1.0 - exp(-max(depth - scaleTop, 0.0) * beyond.a);
        vec3 body = mix(salt.rgb, beyond.rgb, over * 0.85);
#if SCALE == 3
        if (hasSecond > 0.5) {
            // Neither layer is on top: coverage combines as if they were independent. Color is their average by coverage and by place on
            // the shared scale, so that a little of one does not recolor a lot of the other, and equal amounts count the same.
            float otherDepth = saltDepth(secondA, secondB, secondMotion, secondBefore, secondAfter, secondHasMotion, cell, across);
            float otherT = pow(saturate(otherDepth / scaleTop), 1.0 / 3.0);
            vec4 other = textureLod(secondRamp, vec2((otherT * 511.0 + 0.5) / 512.0, 0.5), 0.0);
            float mine = salt.a * t * t, theirs = other.a * otherT * otherT;
            body = mine + theirs > 0.0 ? (body * mine + other.rgb * theirs) / (mine + theirs) : body;
            cover = (1.0 - (1.0 - salt.a) * (1.0 - other.a)) * saltOpacity;
        }
#endif
        surface = mix(surface, body, cover);
        haze = cover;
#if !DAY && !IS_DRAWN
        // Only under color, and nearly whole from where that starts to hide the land. About two pixels wide on a 1200-pixel globe.
        float width = max(radius * 0.0016, 0.8);
        // Meridians meet at the poles, where a pixel spans so many of them that the map would be read at a size that mixes in land or sea
        // a long way off. Past 86 degrees there is no shore, only sea in the north and land in the south, so there it is read closer.
        // Squared by hand: at the pole itself the cosine can round below zero, which pow leaves undefined.
        float share = min(cos(lat) / 0.069756, 1.0);
        vec2 nearPole = vec2(share * share, 1.0);
        float coast = 1.0 - smoothstep(width * 0.6, width * 0.6 + 1.2, shoreDistance(uv, dx * nearPole, dy * nearPole));
        surface *= 1.0 - 0.88 * (1.0 - exp(-40.0 * cover * cover)) * coast * smoothstep(0.1, 0.4, facing);
#endif
    }

#if DAY
    // No lamps by day. Thin shores everywhere, and a soft shade that rounds the globe.
    float line = 1.0 - smoothstep(0.5, 1.4, abs(shore - 0.5) / shoreWidth);
    surface = mix(surface, vec3(0.010, 0.030, 0.090), (IS_DRAWN ? 0.75 : 0.60) * line * smoothstep(0.1, 0.4, facing));
    surface *= mix(0.72, 1.0, smoothstep(0.0, 0.62, facing)) * (1.0 + 0.06 * dot(p, normalize(vec2(-0.6, 0.8))));
    surface = mix(surface, vec3(0.45, 0.66, 0.90), 0.55 * pow(1.0 - facing, 4.0));
#else
#if IS_DRAWN
    // Shores drawn in light, over the data.
    float line = 1.0 - smoothstep(0.5, 1.5, abs(shore - 0.5) / shoreWidth);
    surface += vec3(0.16, 0.50, 0.72) * 0.85 * line * smoothstep(0.02, 0.35, facing);
#endif
#if IS_LIT
    // Lights bloom a little in clear air and more under salt haze.
    // As wide on the screen as on the whole globe, but never as sharp as the lights themselves.
    vec3 near = textureLod(earth, uv, max(2.0 - log2(zoom), 1.0)).rgb, wide = textureLod(earth, uv, max(3.5 - log2(zoom), 1.5)).rgb;
    float warm = max(near.r - near.b * 1.05, 0.0) + max(wide.r - wide.b * 1.05, 0.0);
#if SUN
    warm *= 1.0 - daylight;
#endif
    surface += vec3(1.0, 0.70, 0.38) * warm * mix(0.45, 0.8, haze) * smoothstep(0.0, 0.4, facing);
#endif
    float rim = pow(1.0 - facing, 5.0);
#if SUN
    // Over color it stays as it is without a sun, but for the outermost edge.
    side = mix(side, usual, smoothstep(0.0, 0.4, haze) * (1.0 - smoothstep(0.985, 1.0, r)));
#endif
    surface += air * side * rim * 0.34;
#endif
    result = encodeColor(mix(color, surface, coverage), noise, covered);
}
