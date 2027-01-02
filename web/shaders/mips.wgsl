// Each level is the mean of four texels of the one before it, in linear light.
@group(0) @binding(0) var larger: texture_2d<f32>;
@group(0) @binding(1) var smooth_: sampler;

struct Corner { @builtin(position) position: vec4f, @location(0) uv: vec2f }

@vertex fn corner(@builtin(vertex_index) id: u32) -> Corner {
  let p = vec2f(f32((id << 1) & 2), f32(id & 2));
  return Corner(vec4f(p * vec2f(2.0, -2.0) + vec2f(-1.0, 1.0), 0.0, 1.0), p);
}
@fragment fn halve(in: Corner) -> @location(0) vec4f { return textureSampleLevel(larger, smooth_, in.uv, 0.0); }
