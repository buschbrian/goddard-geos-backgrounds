// The same order as Uniforms in GlobeRenderer.cpp. Pixels count from the top left of the drawing.
layout(std140, binding = 0) uniform Uniforms {
    mat4 toClip;         // from pixels
    vec4 drawn;          // the rectangle of the globe and its glow: left, top, width, height
    vec4 page;           // linear color, then the opacity of the whole item
    vec4 beyond;         // linear color, then how fast it is approached
    vec4 lineColor;      // of borders, straight-alpha sRGB. No alpha draws none
    vec2 center;
    float radius;
    float longitude;
    float latitude;
    float saltOpacity;
    float between;       // 0 shows field A, 1 shows field B
    float hasSalt;
    float hasMotion;
    float hasSecond;     // both layers then share scaleTop
    float secondHasMotion;
    float zoom;          // 1 is the whole globe. Above that it reaches past the disc that shows it
    float scaleTop;
    float scaleBottom;
    float colorStep;     // 1/255, for the dither
    float lineWidth;
    vec2 linesFrom;      // the top left pixel of the borders' own texture
    vec2 linesSize;
    vec4 sun;            // toward it, in the frame where the globe's middle longitude faces the camera. Read with SUN only
};

const float kPi = 3.14159265358979;
const float kDistance = 6.0;   // camera distance in Earth radii

// How much the whole globe would face the camera there, for the shade and the rim of the disc. The closer view keeps them.
float discFacing(vec2 q) {
    float b = kDistance * normalize(vec3(q * kDistance / sqrt(kDistance * kDistance - 1.0), -kDistance)).z;
    return min(sqrt(max(b * b - kDistance * kDistance + 1.0, 0.0)), 1.0);
}
