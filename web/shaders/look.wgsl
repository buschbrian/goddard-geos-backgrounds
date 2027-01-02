// Every look but Night with City Lights and no sun, which globe.wgsl draws: the rest of the globe shader in Sources/SaltCore/Shaders.hpp.
// Put after common.wgsl and globe.wgsl, whose functions it uses. What is not the app's is the closer view, as there.

override DAY: bool = false;
override GLOBE: i32 = 0;   // 0 city lights, 1 dark land, 2 outlines
override HAS_SUN: bool = false;
override LIT: bool = !DAY && GLOBE == 0;
override DRAWN: bool = GLOBE == 2;

// In linear light. The same order as Looks.write in js/look/looks.js.
struct Look {
  page: vec3f,
  air: vec3f,
  sea: vec3f,
  land: vec3f,
  sun: vec3f,   // toward it, in the frame where the globe's middle longitude faces the camera
}
@group(1) @binding(0) var<uniform> look: Look;

// How strongly the air glows at the edge of the disc: bright where the sun is up over the ground there, almost gone where it is night.
fn sunOnEdge(toward: vec2f) -> f32 {
  var far = kDistance;
  if (CLOSE) { far = u.distance; }
  let ray = normalize(vec3f(toward * 0.9999 * far / sqrt(far * far - 1.0), -far));
  let b = far * ray.z;
  let n = vec3f(0.0, 0.0, far) + ray * (-b - sqrt(max(b * b - far * far + 1.0, 0.0)));
  let cl = cos(u.latitude);
  let sl = sin(u.latitude);
  return mix(0.05, 1.0, smoothstep(-0.25, 0.30, dot(vec3f(n.x, n.y * cl + n.z * sl, n.z * cl - n.y * sl), look.sun)));
}

// The blue light of Black Marble's ground with the city lights taken out. Its land is blue and its lights are warm, so red tells how
// much of the blue is theirs. In the middle of a city nothing of the ground is left, and it is filled in from the country around.
fn groundUnderLights(texel: vec3f) -> f32 { return (texel.b - 0.7 * texel.r) / 0.75; }

@fragment fn look_(@builtin(position) position: vec4f) -> @location(0) vec4f {
  var p = (position.xy - u.center) / u.radius;
  p.y = -p.y;
  let r = length(p);

  // Rim light favors the upper left, like a sun just behind that edge.
  let usual = 0.55 + 0.45 * dot(p / max(r, 1e-4), normalize(vec2f(-0.6, 0.8)));
  var side = usual;
  if (HAS_SUN) { side = sunOnEdge(p / max(r, 1e-4)); }
  let above = max(r - 1.0, 0.0);
  // The glow ends before the words beside the globe.
  let ends = 1.0 - smoothstep(1.06, 1.24, r);
  var color = look.page;
  if (DAY) {
    // On a light page the air is a soft blue shade, not a light.
    color = mix(look.page, look.air, 0.55 * exp(-above * 45.0) * ends);
  } else {
    var glow = look.air * side * (0.26 * exp(-above * 60.0) + 0.030 * exp(-above * 12.0));
    // Where the sun is up the air is wider and brighter, which tells day from night when a layer covers the whole globe.
    if (HAS_SUN) { glow += vec3f(0.16, 0.42, 0.95) * side * side * 0.32 * exp(-above * 28.0) * (1.0 - smoothstep(1.01, 1.07, r)); }
    color = look.page + glow * ends;
  }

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
  var shore = 0.0;       // how much of the pixel is land
  var shoreline = 0.0;   // pixels from the coast
  if (!LIT || HAS_SUN) {
    shore = textureSampleGrad(land, wide, uv, dx, dy).r;
    shoreline = abs(shore - 0.5) / max(fwidth(shore), 1e-4);
  }
  // Nothing of the globe is here: only the page and the glow are left.
  if (r > 1.0 + 3.0 * edge) { return encodeColor(color, noise, 0.0); }

  let line = textureLoad(lines, vec2u(position.xy), 0);
  let ground = smoothstep(0.35, 0.65, shore);
  let round = mix(0.35, 1.0, smoothstep(0.0, 0.55, facing));
  let inland = smoothstep(-1.12, -1.02, lat);   // 0 in Antarctica, which is a flat pale fill in the picture
  var surface = mix(look.sea, look.land, ground);
  if (!DAY) { surface *= round; }
  var raw = vec3f();   // the picture itself
  if (LIT) {
    // Four taps to a pixel, as in globe.wgsl.
    var spread = vec2f();
    if (CLOSE) { spread = 1.4 * (1.0 - 1.0 / u.zoom) / vec2f(textureDimensions(earth)); }
    var lights = vec3f();
    for (var i = 0; i < 4; i++) {
      let o = vec2f(f32(i & 1), f32(i >> 1)) * 0.5 - 0.25;
      var texel = textureSampleGrad(earth, wide, select(uv + dx * o.x + dy * o.y, uv + dx * o.x + dy * o.y + o * spread, CLOSE), dx * 0.5, dy * 0.5).rgb;
      raw += 0.25 * texel;
      let bright = dot(texel, vec3f(0.2126, 0.7152, 0.0722));
      let lit = smoothstep(0.035, 0.16, bright);
      texel = mix(bright * vec3f(0.55, 0.95, 1.90), texel, max(lit, 0.08));
      lights += 0.25 * (texel * mix(1.5, 1.9, lit) + vec3f(0.0008, 0.0020, 0.0056));
    }
    if (CLOSE) { lights /= 1.0 + max(max(lights.r, lights.g), lights.b) * (1.0 - 1.0 / u.zoom); }
    surface = mix(vec3f(0.0035, 0.0060, 0.0130) * smoothstep(0.0, 0.5, facing), lights * round, inland * 0.88 + 0.12);
  }

  // Twilight runs from a sun 12 degrees below the horizon to 6 above. Both sides are the same ground, without the city lights by day
  // and darker by night, which leaves the day side about as dark as the globe without a sun. Any brighter, and faint data would fade into it.
  var daylight = 0.0;
  if (HAS_SUN) {
    daylight = smoothstep(-0.21, 0.10, dot(g, look.sun));
    var height = 0.019;   // the land's luminance by day
    var lamps = 0.0;
    if (LIT) {
      let warmth = raw.r - raw.b / 2.8;
      let around = clamp(groundUnderLights(textureSampleLevel(earth, wide, uv, log2(f32(textureDimensions(earth).x)) - 8.0).rgb), 0.0, 0.05);
      let blue = mix(clamp(groundUnderLights(raw), 0.0, 0.05), around, smoothstep(0.01, 0.06, warmth));
      height = mix(0.0105, clamp(0.0019 + 0.6 * blue, 0.0105, 0.019), inland);
      lamps = smoothstep(0.0, 0.012, warmth);
    }
    let sunlit = mix(vec3f(0.0026, 0.0054, 0.0114), select(height * vec3f(1.05, 1.00, 0.86), vec3f(0.0032, 0.0066, 0.0136), DRAWN), ground) * round;
    let night = mix(vec3f(0.0007, 0.0021, 0.0060), select(height * vec3f(0.21, 0.31, 0.60), vec3f(0.0009, 0.0026, 0.0070), DRAWN), ground) * round;
    surface = mix(mix(night, surface, lamps), sunlit, daylight);
  }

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
    // Above the scale's top the hue holds, and it goes on lighter at night or darker by day.
    let past = 1.0 - exp(-max(depth - u.scaleTop, 0.0) * u.beyond.a);
    surface = mix(surface, mix(salt.rgb, u.beyond.rgb, past * 0.85), salt.a);
    haze = salt.a;
    if (!DAY && !DRAWN) {
      // The coast, only under color, as in globe.wgsl.
      let width = max(u.radius * 0.0016, 0.8);
      let share = min(cos(lat) / 0.069756, 1.0);
      let closer = vec2f(share * share, 1.0);
      var coast = 1.0 - smoothstep(width * 0.6, width * 0.6 + 1.2, shoreDistance(uv, dx * closer, dy * closer));
      if (CLOSE) { coast = mix(coast, line.g, u.drawnCoast); }
      surface *= 1.0 - 0.88 * (1.0 - exp(-40.0 * haze * haze)) * coast * smoothstep(0.1, 0.4, facing);
    }
  }

  if (DAY) {
    // No lamps by day. Thin shores everywhere, and a soft shade that rounds the globe.
    var coast = 1.0 - smoothstep(0.5, 1.4, shoreline);
    if (CLOSE) { coast = mix(coast, line.g, u.drawnCoast); }
    surface = mix(surface, vec3f(0.010, 0.030, 0.090), select(0.60, 0.75, DRAWN) * coast * smoothstep(0.1, 0.4, facing));
    surface *= mix(0.72, 1.0, smoothstep(0.0, 0.62, facing)) * (1.0 + 0.06 * dot(p, normalize(vec2f(-0.6, 0.8))));
    surface = mix(surface, vec3f(0.45, 0.66, 0.90), 0.55 * pow(1.0 - facing, 4.0));
    return encodeColor(mix(color, surface, coverage), noise, line.r);
  }

  if (DRAWN) {
    // Shores drawn in light, over the data.
    var coast = 1.0 - smoothstep(0.5, 1.5, shoreline);
    if (CLOSE) { coast = mix(coast, line.g, u.drawnCoast); }
    surface += vec3f(0.16, 0.50, 0.72) * 0.85 * coast * smoothstep(0.02, 0.35, facing);
  }

  if (LIT) {
    // Lights bloom a little in clear air and more under salt haze.
    let near = textureSampleLevel(earth, wide, uv, select(2.0, max(2.0 - log2(u.zoom), 1.0), CLOSE)).rgb;
    let far = textureSampleLevel(earth, wide, uv, select(3.5, max(3.5 - log2(u.zoom), 1.5), CLOSE)).rgb;
    let warm = (max(near.r - near.b * 1.05, 0.0) + max(far.r - far.b * 1.05, 0.0)) * (1.0 - daylight);
    surface += vec3f(1.0, 0.70, 0.38) * warm * mix(0.45, 0.8, haze) * smoothstep(0.0, 0.4, facing);
  }

  // Over color the rim stays as it is without a sun, but for the outermost edge.
  if (HAS_SUN) { side = mix(side, usual, smoothstep(0.0, 0.4, haze) * (1.0 - smoothstep(0.985, 1.0, r))); }
  surface += look.air * side * pow(1.0 - facing, 5.0) * 0.34;
  return encodeColor(mix(color, surface, coverage), noise, line.r);
}
