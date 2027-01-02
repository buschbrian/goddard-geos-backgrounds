// Country borders, and for a closer view the coasts, drawn into a texture of their own that the globe reads. From borderQuad in Sources/SaltCore/Shaders.hpp.

@group(0) @binding(1) var<storage, read> points: array<u32>;   // pairs of int16 as in the file, longitude in the low half, 1/180 degree

struct Border {
  @builtin(position) position: vec4f,
  @location(0) @interpolate(linear, center) across: f32,   // pixels from the middle of the line
  @location(1) @interpolate(linear, center) facing: f32,
}

override IS_COAST: bool = false;   // the rings of the land, which also run along the date line and the South Pole

fn isGap(point: u32) -> bool { return (point & 0xffffu) == 0x8000u; }

// Where a point stands in pixels, the reverse of what the globe does for a pixel, and how much it faces the camera.
fn onScreen(point: u32) -> vec3f {
  let at = vec2f(vec2i(extractBits(i32(point), 0u, 16u), extractBits(i32(point), 16u, 16u))) / 180.0 * (kPi / 180.0) - vec2f(u.longitude, 0.0);
  let g = vec3f(cos(at.y) * sin(at.x), sin(at.y), cos(at.y) * cos(at.x));
  let cl = cos(u.latitude);
  let sl = sin(u.latitude);
  let n = vec3f(g.x, g.y * cl - g.z * sl, g.y * sl + g.z * cl);
  if (CLOSE) {
    let p = n.xy * u.reach / (u.distance - n.z);
    return vec3f(u.center + u.radius * vec2f(p.x, -p.y), dot(n, normalize(vec3f(0.0, 0.0, u.distance) - n)));
  }
  let p = n.xy * sqrt(kDistance * kDistance - 1.0) / (kDistance - n.z);
  return vec3f(u.center + u.radius * vec2f(p.x, -p.y), dot(n, normalize(vec3f(0.0, 0.0, kDistance) - n)));
}

fn isCut(a: u32, b: u32) -> bool {
  let p = vec2i(extractBits(i32(a), 0u, 16u), extractBits(i32(a), 16u, 16u));
  let q = vec2i(extractBits(i32(b), 0u, 16u), extractBits(i32(b), 16u, 16u));
  return (abs(p.x) == 32400 && p.x == q.x) || (p.y == -16200 && q.y == -16200);
}

fn direction(start: vec2f, end: vec2f, otherwise: vec2f) -> vec2f {
  let d = end - start;
  if (dot(d, d) > 1e-6) { return normalize(d); }
  return otherwise;
}

// One segment as a quad. Neighbors share the two corners at their joint, so a line has no gaps.
@vertex fn borderQuad(@builtin(vertex_index) corner: u32, @builtin(instance_index) i: u32) -> Border {
  var out = Border(vec4f(0.0, 0.0, 0.0, 1.0), 0.0, 0.0);
  if (isGap(points[i]) || isGap(points[i + 1])) { return out; }
  if (IS_COAST && isCut(points[i], points[i + 1])) { return out; }
  let a = onScreen(points[i]);
  let b = onScreen(points[i + 1]);
  if (min(a.z, b.z) <= 0.0) { return out; }
  let isEnd = corner > 1;
  let here = select(a, b, isEnd);
  let beside = points[select(i - 1, i + 2, isEnd)];
  let along = direction(a.xy, b.xy, vec2f(1.0, 0.0));
  var other = along;
  if (!isGap(beside)) {
    let next = onScreen(beside).xy;
    if (isEnd) { other = direction(b.xy, next, along); } else { other = direction(next, a.xy, along); }
  }
  let middle = direction(vec2f(), along + other, along);
  let side = select(-1.0, 1.0, (corner & 1) == 1);
  let reach = select(u.lineWidth, u.coastWidth, IS_COAST) * 0.5 + 0.5;
  // A sharp turn would make a long spike.
  let at = here.xy + vec2f(-middle.y, middle.x) * side * reach / max(dot(middle, along), 0.5);
  out.position = vec4f((at / u.size * 2.0 - 1.0) * vec2f(1.0, -1.0), 0.0, 1.0);
  out.across = side * reach;
  out.facing = here.z;
  return out;
}

// Blended by the larger value, so a joint or a crossing is no stronger than a line.
@fragment fn borderLine(in: Border) -> @location(0) vec4f {
  return vec4f((1.0 - smoothstep(-0.5, 0.5, abs(in.across) - select(u.lineWidth, u.coastWidth, IS_COAST) * 0.5)) * smoothstep(0.05, 0.45, in.facing));
}
