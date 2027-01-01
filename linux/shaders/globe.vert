#version 440
#extension GL_GOOGLE_include_directive : require
#include "globe_uniforms.glsl"

layout(location = 0) out vec2 pixel;

void main() {
    pixel = drawn.xy + vec2(gl_VertexIndex & 1, gl_VertexIndex >> 1) * drawn.zw;
    gl_Position = toClip * vec4(pixel, 0.0, 1.0);
}
