// Put before globe.wgsl and borders.wgsl. The same order as Globe.draw in globe.js. Pixels count from the top left.
struct Uniforms {
  center: vec2f,
  radius: f32,
  longitude: f32,
  latitude: f32,
  between: f32,       // 0 shows field A, 1 shows field B
  hasField: f32,
  beyond: vec4f,      // linear color, then how fast it is approached
  lineColor: vec4f,   // of borders, straight-alpha sRGB
  size: vec2f,        // of the canvas
  lineWidth: f32,
  scaleTop: f32,
  scaleBottom: f32,
}
@group(0) @binding(0) var<uniform> u: Uniforms;

const kPi = 3.14159265358979;
const kDistance = 6.0;   // camera distance in Earth radii
