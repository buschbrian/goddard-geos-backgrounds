#version 440
#extension GL_GOOGLE_include_directive : require
#include "globe_uniforms.glsl"

// One segment from a to b, and the points on both sides of it. Each holds two 16-bit numbers, the longitude in the low half,
// because QRhi gives OpenGL a pair of shorts as floats. 1/180 degree each.
layout(location = 0) in int previous;
layout(location = 1) in int a;
layout(location = 2) in int b;
layout(location = 3) in int next;

layout(location = 0) out float across;   // pixels from the middle of the line
layout(location = 1) out float facing;

bool isGap(int point) { return (point & 0xffff) == 0x8000; }

// Where a point stands in pixels, the reverse of what the globe does for a pixel, and how much it faces the camera.
vec3 onScreen(int point) {
    vec2 at = vec2((point << 16) >> 16, point >> 16) / 180.0 * (kPi / 180.0) - vec2(longitude, 0.0);
    vec3 g = vec3(cos(at.y) * sin(at.x), sin(at.y), cos(at.y) * cos(at.x));
    float cl = cos(latitude), sl = sin(latitude);
    vec3 n = vec3(g.x, g.y * cl - g.z * sl, g.y * sl + g.z * cl);
    vec2 p = zoom * n.xy * sqrt(kDistance * kDistance - 1.0) / (kDistance - n.z);
    return vec3(center + radius * vec2(p.x, -p.y), dot(n, normalize(vec3(0.0, 0.0, kDistance) - n)));
}

vec2 direction(vec2 from, vec2 to, vec2 otherwise) {
    vec2 d = to - from;
    return dot(d, d) > 1e-6 ? normalize(d) : otherwise;
}

// A segment is a quad. Neighbors share the two corners at their joint, so a line has no gaps.
void main() {
    gl_Position = vec4(0.0, 0.0, 0.0, 1.0);
    across = 0.0;
    facing = 0.0;
    if (isGap(a) || isGap(b)) return;
    vec3 from = onScreen(a), to = onScreen(b);
    if (min(from.z, to.z) <= 0.0) return;
    bool isEnd = gl_VertexIndex > 1;
    vec3 here = isEnd ? to : from;
    int beside = isEnd ? next : previous;
    vec2 along = direction(from.xy, to.xy, vec2(1.0, 0.0)), other = along;
    if (!isGap(beside)) other = isEnd ? direction(to.xy, onScreen(beside).xy, along) : direction(onScreen(beside).xy, from.xy, along);
    vec2 middle = direction(vec2(0.0), along + other, along);
    float side = (gl_VertexIndex & 1) == 1 ? 1.0 : -1.0, reach = lineWidth * 0.5 + 0.5;
    // A sharp turn would make a long spike.
    vec2 at = here.xy + vec2(-middle.y, middle.x) * side * reach / max(dot(middle, along), 0.5);
    // Not turned over for any backend: the globe reads the texture by its rows.
    gl_Position = vec4((at - linesFrom) / linesSize * 2.0 - 1.0, 0.0, 1.0);
    across = side * reach;
    facing = here.z;
}
