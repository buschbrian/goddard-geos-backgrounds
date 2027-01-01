#version 440
#extension GL_GOOGLE_include_directive : require
#include "globe_uniforms.glsl"

layout(location = 0) in float across;
layout(location = 1) in float facing;
layout(location = 0) out float covered;

// Blended by the larger value, so a joint or a crossing is no stronger than a line.
void main() {
    float faces = facing;
    if (zoom > 1.0) {
        vec2 p = (gl_FragCoord.xy + linesFrom - center) / radius;
        faces = min(faces, dot(p, p) < 1.0 ? discFacing(p) : 0.0);
    }
    covered = (1.0 - smoothstep(-0.5, 0.5, abs(across) - lineWidth * 0.5)) * smoothstep(0.05, 0.45, faces);
}
