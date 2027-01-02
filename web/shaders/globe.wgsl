// The app's globe: Sources/SaltCore/Shaders.hpp, Night theme with city lights, one layer, no sun.
// What is left out here: the other looks and a second layer. A closer view is not the app's: here the camera comes down, and the disc grows past the screen.

@group(0) @binding(1) var earth: texture_2d<f32>;
@group(0) @binding(2) var land: texture_2d<f32>;
@group(0) @binding(3) var lines: texture_2d<f32>;
@group(0) @binding(4) var fieldA: texture_2d<f32>;
@group(0) @binding(5) var fieldB: texture_2d<f32>;
@group(0) @binding(6) var<uniform> ramp: array<vec4f, 512>;
@group(0) @binding(7) var wide: sampler;     // repeats around the globe, with anisotropy
@group(0) @binding(8) var plain: sampler;    // the same without

// Movement from field A to B, and across the intervals before and after, in grid cells. All zero where one field is held.
@group(0) @binding(9) var motion: texture_2d<f32>;
@group(0) @binding(10) var motionBefore: texture_2d<f32>;
@group(0) @binding(11) var motionAfter: texture_2d<f32>;

override SCALE: i32 = 0;   // 0 square root, 1 linear, 2 logarithmic

const kGrid = vec2f(1152.0, 721.0);

@vertex fn screenTriangle(@builtin(vertex_index) id: u32) -> @builtin(position) vec4f {
  return vec4f(vec2f(f32((id << 1) & 2), f32(id & 2)) * 2.0 - 1.0, 0.0, 1.0);
}

// Catmull-Rom passes through every model value; bilinear shows the 17-mile grid as diamonds.
// Contrast above 0 also removes that share of a cubic B-spline blur of the same 4 by 4 values, for blended fields.
fn sampleField(field: texture_2d<f32>, cell: vec2f, contrast: f32) -> f32 {
  let base = floor(cell - 0.5) + 0.5;
  let f = cell - base;
  // Each weight is Catmull-Rom's times (1 + c), less c times the spline's, gathered by powers of f.
  let c = contrast;
  let w0 = f * (f * (f * (-0.5 - c / 3.0) + (1.0 + 0.5 * c)) - 0.5) - c / 6.0;
  let w1 = f * f * (f * (1.5 + c) - (2.5 + 1.5 * c)) + (1.0 + c / 3.0);
  let w3 = f * f * (f * (0.5 + c / 3.0) - 0.5 * (1.0 + c));
  let w2 = 1.0 - w0 - w1 - w3;
  // Four gathers read the 16 texels themselves.
  // Gather returns (left, below), (right, below), (right, above), (left, above), "below" being the later row.
  let lo = (base - 0.5) / kGrid;
  let hi = (base + 1.5) / kGrid;
  var nw = textureGather(0, field, plain, lo);
  var ne = textureGather(0, field, plain, vec2f(hi.x, lo.y));
  var sw = textureGather(0, field, plain, vec2f(lo.x, hi.y));
  var se = textureGather(0, field, plain, hi);
  if (SCALE == 2) {
    // On a logarithm that bends at the scale's bottom a downpour is a gentle hill, not a spike.
    nw = log(1.0 + nw / u.scaleBottom); ne = log(1.0 + ne / u.scaleBottom);
    sw = log(1.0 + sw / u.scaleBottom); se = log(1.0 + se / u.scaleBottom);
  }
  let wx = vec4f(w0.x, w1.x, w2.x, w3.x);
  let wy = vec4f(w0.y, w1.y, w2.y, w3.y);
  let rows = vec4f(dot(vec4f(nw.wz, ne.wz), wx), dot(vec4f(nw.xy, ne.xy), wx), dot(vec4f(sw.wz, se.wz), wx), dot(vec4f(sw.xy, se.xy), wx));
  var sum = dot(rows, wy);
  if (SCALE == 2) {
    // What is left of the curve's dip beside a peak stays within the four values around.
    let around = vec4f(nw.y, ne.x, sw.z, se.w);
    sum = clamp(sum, min(min(around.x, around.y), min(around.z, around.w)), max(max(around.x, around.y), max(around.z, around.w)));
    sum = (exp(sum) - 1.0) * u.scaleBottom;
  } else if (CLOSE) {
    // Beside a steep edge the curve dips under every value there, which close in shows as black spots. So here it stays within the four
    // values around. The whole globe is drawn as in the app. It comes in with the first of the zoom, so that nothing jumps.
    let around = vec4f(nw.y, ne.x, sw.z, se.w);
    let within = clamp(sum, min(min(around.x, around.y), min(around.z, around.w)), max(max(around.x, around.y), max(around.z, around.w)));
    sum = mix(sum, within, saturate((u.zoom - 1.0) * 4.0));
  }
  return max(sum, 0.0);
}

// Averages a few taps where many grid cells fall on one pixel, near the edge and the pole. One tap would shimmer.
fn saltDepth(cell: vec2f, across: vec2f) -> f32 {
  // The path leaves and reaches each field at the average speed of the intervals on both sides, so it never turns sharply.
  let s = u.between;
  let e = 1.0 - s;
  let whole = s * s * (3.0 - 2.0 * s);
  let leave = 0.5 * s * e * e;
  let reach = -0.5 * s * s * e;
  // Mostly eased, so growth and decay barely switch rate at a field. Fully eased, they would pulse within each interval.
  let blend = mix(s, whole, 0.75);
  // Two fields never line up exactly, so their blend loses fine contrast. This gives back over half of what is lost: nothing at a field, most halfway.
  let contrast = 0.8 * blend * (1.0 - blend);
  // Slide both real fields along the estimated path. At 0 and 1 this is exactly NASA's field.
  // Movement hardly changes over one pixel, so it is read once for all its taps.
  let at = ((cell - 0.5) * 0.5 + 0.5) / vec2f(576.0, 361.0);
  let full = textureSampleLevel(motion, plain, at, 0.0).rg;
  let last = textureSampleLevel(motionBefore, plain, at, 0.0).rg;
  let next = textureSampleLevel(motionAfter, plain, at, 0.0).rg;
  let moved = whole * full + leave * (last + full) + reach * (full + next);
  // Summed from its own small parts. As full - moved, rounding at 1 shifted the lookup by a hair.
  let remain = e * e * (1.0 + 2.0 * s) * full - leave * (last + full) - reach * (full + next);
  let taps = clamp(i32(ceil(length(across) * 1.5)), 1, 6);
  var sum = 0.0;
  for (var i = 0; i < taps; i++) {
    let c = cell + across * ((f32(i) + 0.5) / f32(taps) - 0.5);
    sum += mix(sampleField(fieldA, c - moved, contrast), sampleField(fieldB, c + remain, contrast), blend);
  }
  return sum / f32(taps);
}

fn rampColor(t: f32) -> vec4f {
  let at = t * 511.0;
  let i = min(u32(at), 510u);
  return mix(ramp[i], ramp[i + 1], at - f32(i));
}

// Pixels from the shore of the whole globe, where the land map crosses one half. Read a texel or more apart, so the map's own steps do not show in the line.
fn shoreDistance(uv: vec2f, dx: vec2f, dy: vec2f) -> f32 {
  let size = vec2f(textureDimensions(land));
  let reach = clamp(1.0 / max(max(length(dx * size), length(dy * size)), 1e-4), 1.0, 8.0);
  let x = dx * reach;
  let y = dy * reach;
  let left = textureSampleGrad(land, plain, uv - x, dx, dy).r;
  let right = textureSampleGrad(land, plain, uv + x, dx, dy).r;
  let below = textureSampleGrad(land, plain, uv - y, dx, dy).r;
  let above = textureSampleGrad(land, plain, uv + y, dx, dy).r;
  let middle = (2.0 * textureSampleGrad(land, plain, uv, dx, dy).r + left + right + below + above) / 6.0;
  return abs(middle - 0.5) * 2.0 * reach / max(length(vec2f(right - left, above - below)), 0.2);
}

// The color as the screen takes it, with the borders over the globe. A fixed half-step of noise hides banding in the dark gradients.
fn encodeColor(color: vec3f, noise: f32, covered: f32) -> vec4f {
  let encoded = select(1.055 * pow(max(color, vec3f()), vec3f(1.0 / 2.4)) - 0.055, color * 12.92, color <= vec3f(0.0031308));
  return vec4f(mix(encoded, u.lineColor.rgb, u.lineColor.a * covered) + noise / 255.0, 1.0);
}

@fragment fn globe(@builtin(position) position: vec4f) -> @location(0) vec4f {
  var p = (position.xy - u.center) / u.radius;
  p.y = -p.y;
  let r = length(p);

  // Rim light favors the upper left, like a sun just behind that edge.
  let side = 0.55 + 0.45 * dot(p / max(r, 1e-4), normalize(vec2f(-0.6, 0.8)));
  let air = vec3f(0.10, 0.34, 0.95);
  let over = max(r - 1.0, 0.0);
  // The glow ends inside the drawn square, so the square's edge never shows. The page behind is black.
  let color = air * side * (0.26 * exp(-over * 60.0) + 0.030 * exp(-over * 12.0)) * (1.0 - smoothstep(1.06, 1.24, r));

  let edge = 1.0 / u.radius;
  let coverage = 1.0 - smoothstep(1.0 - edge, 1.0 + edge, r);
  let noise = fract(52.9829189 * fract(dot(position.xy, vec2f(0.06711056, 0.00583715)))) - 0.5;

  // Derivatives need every pixel to come this far, so clamp to the disc instead of branching.
  let q = p * min(1.0, 0.9999 / max(r, 1e-4));
  var ray = normalize(vec3f(q * kDistance / sqrt(kDistance * kDistance - 1.0), -kDistance));
  let b = kDistance * ray.z;
  var n = vec3f(0.0, 0.0, kDistance) + ray * (-b - sqrt(max(b * b - kDistance * kDistance + 1.0, 0.0)));
  if (CLOSE) {
    ray = normalize(vec3f(q * u.distance / u.reach, -u.distance));
    let b = u.distance * ray.z;
    n = vec3f(0.0, 0.0, u.distance) + ray * (-b - sqrt(max(b * b - u.distance * u.distance + 1.0, 0.0)));
  }
  let facing = saturate(dot(n, -ray));

  let cl = cos(u.latitude);
  let sl = sin(u.latitude);
  let g = vec3f(n.x, n.y * cl + n.z * sl, n.z * cl - n.y * sl);
  let lat = asin(clamp(g.y, -1.0, 1.0));
  let lon = atan2(g.x, g.z) + u.longitude;

  let uv = vec2f(lon / (2.0 * kPi) + 0.5, 0.5 - lat / kPi);
  var dx = dpdx(uv);
  var dy = dpdy(uv);
  dx.x -= round(dx.x);
  dy.x -= round(dy.x);
  // Nothing of the globe is here: only the glow is left.
  if (r > 1.0 + 3.0 * edge) { return encodeColor(color, noise, 0.0); }

  // Four taps to a pixel. Black Marble has about a texel to each, so with one the lights twinkle as they turn.
  // Where a texel covers several pixels the taps also spread across it, or its square would show.
  var spread = vec2f();
  if (CLOSE) { spread = 1.4 * (1.0 - 1.0 / u.zoom) / vec2f(textureDimensions(earth)); }
  var lights = vec3f();
  for (var i = 0; i < 4; i++) {
    let o = vec2f(f32(i & 1), f32(i >> 1)) * 0.5 - 0.25;
    var texel = textureSampleGrad(earth, wide, select(uv + dx * o.x + dy * o.y, uv + dx * o.x + dy * o.y + o * spread, CLOSE), dx * 0.5, dy * 0.5).rgb;
    // Black Marble tints dark land violet. Cool it toward the ocean's navy and leave the lights alone.
    let bright = dot(texel, vec3f(0.2126, 0.7152, 0.0722));
    let lit = smoothstep(0.035, 0.16, bright);
    texel = mix(bright * vec3f(0.55, 0.95, 1.90), texel, max(lit, 0.08));
    lights += 0.25 * (texel * mix(1.5, 1.9, lit) + vec3f(0.0008, 0.0020, 0.0056));
  }
  // Closer, a large city fills many pixels and would be one white patch, so its brightest parts are eased to keep their shape.
  if (CLOSE) { lights /= 1.0 + max(max(lights.r, lights.g), lights.b) * (1.0 - 1.0 / u.zoom); }
  var surface = lights * mix(0.35, 1.0, smoothstep(0.0, 0.55, facing));
  // Black Marble's Antarctica is a flat pale fill. Dim it so it does not outshine the salt.
  surface = mix(vec3f(0.0035, 0.0060, 0.0130) * smoothstep(0.0, 0.5, facing), surface, smoothstep(-1.12, -1.02, lat) * 0.88 + 0.12);

  let line = textureLoad(lines, vec2u(position.xy), 0);
  var haze = 0.0;
  if (u.hasField > 0.5) {
    var cell = vec2f((lon / (2.0 * kPi) + 0.5) * 1152.0 + 0.5, (lat / kPi + 0.5) * 720.0 + 0.5);
    cell.x -= 1152.0 * floor(cell.x / 1152.0);
    let cx = dx * vec2f(1152.0, -720.0);
    let cy = dy * vec2f(1152.0, -720.0);
    let depth = saltDepth(cell, select(cy, cx, dot(cx, cx) > dot(cy, cy)));
    let along = saturate((depth - u.scaleBottom) / (u.scaleTop - u.scaleBottom));
    var t = sqrt(along);
    if (SCALE == 1) { t = along; }
    if (SCALE == 2) { t = saturate(log(max(depth, u.scaleBottom) / u.scaleBottom) / log(u.scaleTop / u.scaleBottom)); }
    let salt = rampColor(t);
    let cover = salt.a;
    // Above the scale's top the hue holds and brightness eases up, so the strongest salt keeps its shape.
    let past = 1.0 - exp(-max(depth - u.scaleTop, 0.0) * u.beyond.a);
    surface = mix(surface, mix(salt.rgb, u.beyond.rgb, past * 0.85), cover);
    haze = cover;
    // The coast, only under color, and nearly whole from where that starts to hide the land. About two pixels wide on a 1200-pixel globe.
    let width = max(u.radius * 0.0016, 0.8);
    // Meridians meet at the poles, where a pixel spans so many of them that the map would be read at a size that mixes in land or sea
    // a long way off. Past 86 degrees there is no shore, only sea in the north and land in the south, so there it is read closer.
    let share = min(cos(lat) / 0.069756, 1.0);
    let closer = vec2f(share * share, 1.0);
    var coast = 1.0 - smoothstep(width * 0.6, width * 0.6 + 1.2, shoreDistance(uv, dx * closer, dy * closer));
    // Closer, the map's texels would show as steps.
    if (CLOSE) { coast = mix(coast, line.g, u.drawnCoast); }
    surface *= 1.0 - 0.88 * (1.0 - exp(-40.0 * cover * cover)) * coast * smoothstep(0.1, 0.4, facing);
  }

  // Lights bloom a little in clear air and more under salt haze, as wide on the screen as on the whole globe.
  let near = textureSampleLevel(earth, plain, uv, select(2.0, max(2.0 - log2(u.zoom), 1.0), CLOSE)).rgb;
  let far = textureSampleLevel(earth, plain, uv, select(3.5, max(3.5 - log2(u.zoom), 1.5), CLOSE)).rgb;
  let warm = max(near.r - near.b * 1.05, 0.0) + max(far.r - far.b * 1.05, 0.0);
  surface += vec3f(1.0, 0.70, 0.38) * warm * mix(0.45, 0.8, haze) * smoothstep(0.0, 0.4, facing);

  surface += air * side * pow(1.0 - facing, 5.0) * 0.34;
  return encodeColor(mix(color, surface, coverage), noise, line.r);
}
