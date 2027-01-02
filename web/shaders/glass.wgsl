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
  saturation: f32,
}
struct Pane { box: vec4f, radius: f32, rim: f32, opacity: f32, unused: f32 }

@group(0) @binding(0) var<uniform> u: Uniforms;
@group(0) @binding(1) var<storage, read> panes: array<Pane>;
@group(0) @binding(2) var picture: texture_2d<f32>;
@group(0) @binding(3) var halved: texture_2d<f32>;
@group(0) @binding(4) var smooth_: sampler;
@group(0) @binding(5) var<uniform> shape: array<vec4f, 65>;   // from lens.js: the shift and the stretch

override LEVELS: f32 = 6.0;
const kLight = vec2f(-0.6, -0.8);   // towards the light, above and to the left
const kLuma = vec3f(0.2126, 0.7152, 0.0722);

fn square(id: u32) -> vec2f { return vec2f(f32(id & 1), f32(id >> 1)); }
fn onScreen(pixels: vec2f, size: vec2f) -> vec4f { return vec4f(pixels / size * vec2f(2.0, -2.0) + vec2f(-1.0, 1.0), 0.0, 1.0); }

@vertex fn whole(@builtin(vertex_index) id: u32) -> @builtin(position) vec4f { return onScreen(square(id), vec2f(1.0)); }
@fragment fn same(@builtin(position) at: vec4f) -> @location(0) vec4f { return textureLoad(picture, vec2u(at.xy), 0); }

// Every halved picture is half of the one before, so one place in the page is at one place in all of them.
@vertex fn around(@builtin(vertex_index) id: u32, @builtin(instance_index) index: u32) -> @builtin(position) vec4f {
  let box = panes[index].box * u.ratio;
  return onScreen(box.xy - u.reach + square(id) * (box.zw + 2.0 * u.reach), u.evened);
}
@fragment fn halve(@builtin(position) at: vec4f) -> @location(0) vec4f {
  let size = vec2f(textureDimensions(picture));
  var sum = vec3f(0.0);
  for (var i = 0u; i < 4u; i++) { sum += textureSampleLevel(picture, smooth_, (at.xy * 2.0 + square(i) * 2.0 - 1.0) / size, 0.0).rgb; }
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
  return textureSampleLevel(halved, smooth_, uv, i - 1.0).rgb;
}
fn soft(pixels: vec2f, by: f32) -> vec3f {
  let low = floor(by); let rest = by - low; let sharp = level(pixels, low);
  if (rest < 0.001) { return sharp; }
  return mix(sharp, level(pixels, low + 1.0), rest);
}

fn encode(c: vec3f) -> vec3f { return select(1.055 * pow(max(c, vec3f(1e-6)), vec3f(1.0 / 2.4)) - 0.055, 12.92 * c, c <= vec3f(0.0031308)); }
fn noise(p: vec2f) -> f32 { return fract(52.9829189 * fract(dot(p, vec2f(0.06711056, 0.00583715)))); }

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

  c = max(mix(vec3f(dot(c, kLuma)), c, u.saturation), vec3f(0.0));
  // Bright parts are held down under the words, and less so at the rim, where there are none.
  let over = dot(c, kLuma) / (u.ceiling * mix(6.0, 1.0, smoothstep(0.0, 1.0, t)));
  c = mix(c / (1.0 + over), u.tint.rgb, u.tint.a * mix(0.4, 1.0, smoothstep(0.0, 1.0, t)));

  // Light along the edge: most towards the light, some opposite, where it leaves the glass again, and a little everywhere.
  let facing = dot(out, kLight); let along = clamp(0.5 + 0.5 * dot(p / half, kLight) / 1.4, 0.0, 1.0);
  let lit = 0.16 + 0.84 * pow(max(facing, 0.0), 1.5) * mix(0.35, 1.0, along) + 0.42 * pow(max(-facing, 0.0), 1.5) * mix(1.0, 0.35, along);
  c *= 1.0 - 0.22 * exp(-max(inside - 1.0, 0.0) / 3.0) * (1.0 - 0.5 * max(facing, 0.0));
  c += 0.035 * lit * (1.0 - t) * (1.0 - t);
  var shown = encode(c);
  shown = mix(shown, vec3f(0.97, 0.985, 1.0), lit * exp(-pow(max(inside, 0.0) / 0.95, 2.0)));
  shown += (noise(in.position.xy) + noise(in.position.xy + 37.0) - 1.0) / 255.0;   // so that a slow gradient has no steps
  return vec4f(shown, cover);
}
