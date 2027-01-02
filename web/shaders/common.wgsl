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
  distance: f32,      // of the camera in a closer view, in Earth radii
  reach: f32,         // the square root of distance squared less 1
  zoom: f32,          // how much larger the middle is than on the whole globe
  drawnCoast: f32,    // how much of the coast is from the lines, and not from the land map
  coastWidth: f32,
}
@group(0) @binding(0) var<uniform> u: Uniforms;

const kPi = 3.14159265358979;
const kDistance = 6.0;   // camera distance in Earth radii, for the whole globe

// Whether the camera is closer. The whole globe has pipelines of its own, as in the app, so that it is drawn by exactly the app's arithmetic.
override CLOSE: bool = false;
