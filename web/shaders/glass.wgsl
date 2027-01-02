// Panes of glass over the globe. The same order as Glass.set in js/glass/glass.js. Points are the page's, pixels the canvas's, from the top left.
struct Uniforms {
  size: vec2f,         // of the canvas, in pixels
  evened: vec2f,       // the same, rounded up so that it can be halved again and again
  ratio: f32,          // pixels in a point
  softness: f32,       // which halved picture is seen in the middle of a pane, and at its edge
  edgeSoftness: f32,
  reach: f32,          // pixels around a pane that the blur needs
  tint: vec4f,         // linear color, and how much of it
  ceiling: f32,        // the light that bright parts come near and never reach
}
struct Pane { box: vec4f, radius: f32, rim: f32, opacity: f32, unused: f32 }

@group(0) @binding(0) var<uniform> u: Uniforms;
@group(0) @binding(1) var<storage, read> panes: array<Pane>;
@group(0) @binding(2) var picture: texture_2d<f32>;
@group(0) @binding(3) var halved: texture_2d<f32>;
@group(0) @binding(4) var smooth_: sampler;
@group(0) @binding(5) var<uniform> shape: array<vec4f, 65>;   // from lens.js: the shift and the stretch

override LEVELS: f32 = 6.0;
override LESS: f32 = 2.0;
const kLight = vec2f(-0.6, -0.8);   // towards the light, above and to the left
const kLuma = vec3f(0.2126, 0.7152, 0.0722);

fn square(id: u32) -> vec2f { return vec2f(f32(id & 1), f32(id >> 1)); }
fn onScreen(pixels: vec2f, size: vec2f) -> vec4f { return vec4f(pixels / size * vec2f(2.0, -2.0) + vec2f(-1.0, 1.0), 0.0, 1.0); }

@vertex fn whole(@builtin(vertex_index) id: u32) -> @builtin(position) vec4f { return onScreen(square(id), vec2f(1.0)); }
@fragment fn same(@builtin(position) at: vec4f) -> @location(0) vec4f { return textureLoad(picture, vec2u(at.xy), 0); }

// The first is a quarter of the picture's size, number 2, since the page is never seen through a half, and each after it is half of the one before.
// So one place in the page is at one place in all of them.
@vertex fn around(@builtin(vertex_index) id: u32, @builtin(instance_index) index: u32) -> @builtin(position) vec4f {
  let box = panes[index].box * u.ratio;
  return onScreen(box.xy - u.reach + square(id) * (box.zw + 2.0 * u.reach), u.evened);
}
@fragment fn halve(@builtin(position) at: vec4f) -> @location(0) vec4f {
  let size = vec2f(textureDimensions(picture));
  var sum = vec3f(0.0);
  for (var i = 0u; i < 4u; i++) { sum += textureSampleLevel(picture, smooth_, (at.xy * LESS + square(i) * 2.0 - 1.0) / size, 0.0).rgb; }
  return vec4f(sum / 4.0, 1.0);
}

struct Corner { @builtin(position) position: vec4f, @location(0) @interpolate(flat) index: u32 }
@vertex fn pane(@builtin(vertex_index) id: u32, @builtin(instance_index) index: u32) -> Corner {
  let box = panes[index].box * u.ratio;
  return Corner(onScreen(box.xy - 1.0 + square(id) * (box.zw + 2.0), u.size), index);
}

// Smooth between texels, and so without squares where a small picture is seen large: four samples placed to make a cubic B-spline.
fn level(pixels: vec2f, i: f32) -> vec3f {
  let size = select(u.evened / exp2(i), u.size, i < 0.5); let at = pixels / exp2(i) - 0.5; let whole = floor(at); let f = at - whole; let g = 1.0 - f;
  let w0 = g * g * g / 6.0; let w1 = (4.0 - 6.0 * f * f + 3.0 * f * f * f) / 6.0; let w3 = f * f * f / 6.0; let w2 = 1.0 - w0 - w1 - w3;
  let a = w0 + w1; let b = w2 + w3; let near = (whole - 0.5 + w1 / a) / size; let to = (whole + 1.5 + w3 / b) / size;
  return a.y * (a.x * take(near, i) + b.x * take(vec2f(to.x, near.y), i)) + b.y * (a.x * take(vec2f(near.x, to.y), i) + b.x * take(to, i));
}
fn take(uv: vec2f, i: f32) -> vec3f {
  if (i < 0.5) { return textureSampleLevel(picture, smooth_, uv, 0.0).rgb; }
  return textureSampleLevel(halved, smooth_, uv, i - 2.0).rgb;
}
fn soft(pixels: vec2f, by: f32) -> vec3f {
  let low = select(floor(by), 0.0, by < 2.0); let rest = select(by - low, by / 2.0, by < 2.0); let sharp = level(pixels, low);
  if (rest < 0.001) { return sharp; }
  return mix(sharp, level(pixels, max(low + 1.0, 2.0)), rest);
}

fn encode(c: vec3f) -> vec3f { return select(1.055 * pow(max(c, vec3f(1e-6)), vec3f(1.0 / 2.4)) - 0.055, 12.92 * c, c <= vec3f(0.0031308)); }
fn noise(p: vec2f) -> f32 { return fract(52.9829189 * fract(dot(p, vec2f(0.06711056, 0.00583715)))); }

// Richer as it gets darker, by how much light is held back. A pale color takes on more of its own, and a dark yellow would be an olive,
// so yellow goes towards the orange that the same light is through amber. In Oklab, whose hue stays when the light changes.
const kToCones = mat3x3f(0.4122214708, 0.2119034982, 0.0883024619, 0.5363325363, 0.6806995451, 0.2817188376, 0.0514459929, 0.1073969566, 0.6299787005);
const kToLab = mat3x3f(0.2104542553, 1.9779984951, 0.0259040371, 0.7936177850, -2.4285922050, 0.7827717662, -0.0040720468, 0.4505937099, -0.8086757660);
const kFromLab = mat3x3f(1.0, 1.0, 1.0, 0.3963377774, -0.1055613458, -0.0894841775, 0.2158037573, -0.0638541728, -1.2914855480);
const kFromCones = mat3x3f(4.0767416621, -1.2684380046, -0.0041960863, -3.3077115913, 2.6097574011, -0.7034186147, 0.2309699292, -0.3413193965, 1.7076147010);
fn richer(c: vec3f, held: f32) -> vec3f {
  let lab = kToLab * pow(max(kToCones * c, vec3f(1e-7)), vec3f(1.0 / 3.0));
  let chroma = length(lab.yz); let pale = 1.0 - smoothstep(0.04, 0.24, chroma / lab.x);
  let yellow = smoothstep(0.62, 0.98, dot(lab.yz, vec2f(-0.139, 0.990)) / max(chroma, 1e-5));
  let turn = -0.62 * yellow * held; let co = cos(turn); let si = sin(turn);
  let hue = vec2f(lab.y * co - lab.z * si, lab.y * si + lab.z * co) * (1.1 + held * (1.5 * pale + 0.5 * yellow));
  let cones = kFromLab * vec3f(lab.x, hue);
  return max(kFromCones * (cones * cones * cones), vec3f(0.0));
}

@fragment fn glass(in: Corner) -> @location(0) vec4f {
  let pane = panes[in.index]; let half = pane.box.zw / 2.0; let p = in.position.xy / u.ratio - pane.box.xy - half;
  let edge = abs(p) - half + pane.radius; let inside = pane.radius - length(max(edge, vec2f(0.0))) - min(max(edge.x, edge.y), 0.0);
  let cover = clamp(0.5 + inside * u.ratio, 0.0, 1.0) * pane.opacity;
  if (cover <= 0.0) { discard; }

  // The curved rim. Where it is wider than the corner is round, its slope turns the corner on a wider curve, so that it has no crease.
  let round = max(pane.radius, pane.rim); let q = abs(p) - half + round;
  let beyond = max(q, vec2f(0.0)); let away = length(beyond);
  let out = select(select(vec2f(0.0, 1.0), vec2f(1.0, 0.0), q.x > q.y), beyond / max(away, 1e-6), away > 1e-6) * select(vec2f(-1.0), vec2f(1.0), p >= vec2f(0.0));
  let t = clamp(inside / pane.rim, 0.0, 1.0);
  let step = sqrt(t) * 64.0; let i = min(u32(step), 63u); let bent = mix(shape[i], shape[i + 1u], step - f32(i));

  let middle = smoothstep(0.1, 1.0, t); let by = mix(u.edgeSoftness, u.softness, middle);
  let seen = in.position.xy - out * bent.x * pane.rim * u.ratio;
  var c = soft(seen, clamp(max(by, log2(max(bent.y, 1.0))), 0.0, LEVELS));

  // Bright parts are held down under the words, and less so at the rim, where there are none.
  let most = u.ceiling * mix(4.0, 1.0, smoothstep(0.0, 1.0, t)); let light = dot(c, kLuma); let allowed = light / sqrt(1.0 + light * light / (most * most));
  c = richer(c, 1.0 - allowed / max(light, 1e-6));
  c = mix(c * (allowed / max(dot(c, kLuma), 1e-6)), u.tint.rgb, u.tint.a * mix(0.5, 1.0, smoothstep(0.0, 1.0, t)));

  // Light along the edge: most towards the light, some opposite, where it leaves the glass again, and a little everywhere.
  let facing = dot(out, kLight); let along = clamp(0.5 + 0.5 * dot(p / half, kLight) / 1.4, 0.0, 1.0);
  let lit = 0.16 + 0.84 * pow(max(facing, 0.0), 1.5) * mix(0.35, 1.0, along) + 0.42 * pow(max(-facing, 0.0), 1.5) * mix(1.0, 0.35, along);
  c *= 1.0 - 0.22 * exp(-max(inside - 1.0, 0.0) / 3.0) * (1.0 - 0.5 * max(facing, 0.0));
  c += 0.035 * lit * (1.0 - t) * (1.0 - t);
  var shown = encode(c);
  shown += 0.09 * along * along * max(1.0 - 3.0 * dot(shown, kLuma), 0.0);   // a sheen that shows where the picture is dark, and not under words on a bright one
  shown = mix(shown, vec3f(0.97, 0.985, 1.0), lit * exp(-pow(max(inside, 0.0) / 0.95, 2.0)));
  shown += (noise(in.position.xy) + noise(in.position.xy + 37.0) - 1.0) / 255.0;   // so that a slow gradient has no steps
  return vec4f(shown, cover);
}
