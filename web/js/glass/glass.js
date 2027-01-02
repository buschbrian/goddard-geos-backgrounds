import { STEPS, lookOf, pack, softness, table } from "./lens.js";

const BLUR = 12, EDGE_BLUR = 0.5;   // points, in the middle of a pane, where it is rounded to the nearest halved picture, and at its edge
const LEVELS = 6;   // 0 is the picture, and there is no 1: see glass.wgsl

/** Puts the globe on screen with panes of glass over it. Outside them not one pixel changes.
 *
 *    const glass = await Glass.make(device, format);
 *    glass.set(panes, { width, height, ratio });   // boxes in points, and the canvas in pixels
 *    if (glass.isActive) { draw the globe to glass.target; glass.draw(encoder, view of the canvas); } */
export class Glass {
  panes = new Float32Array(0);
  look = lookOf("12 18 32", "255 255 255");
  isPlain = false;   // for reduced transparency and more contrast, where the page's own panes are solid

  static async make(device, format, code) {
    const glass = Object.assign(new Glass(), { device, format });
    code ??= await fetch(new URL("../../shaders/glass.wgsl", import.meta.url)).then((reply) => {
      if (!reply.ok) throw new Error(`glass.wgsl: ${reply.status}`);
      return reply.text();
    });
    const module = device.createShaderModule({ code });
    const make = (vertex, fragment, target, constants = {}) => device.createRenderPipelineAsync({
      layout: "auto", vertex: { module, entryPoint: vertex }, fragment: { module, entryPoint: fragment, targets: [target], constants },
      primitive: { topology: "triangle-strip" },
    });
    const over = { srcFactor: "src-alpha", dstFactor: "one-minus-src-alpha" };
    [glass.copy, glass.quarter, glass.halve, glass.lens] = await Promise.all([
      make("whole", "same", { format }),
      make("around", "halve", { format: "rgba16float" }, { LESS: 4 }),
      make("around", "halve", { format: "rgba16float" }),
      make("pane", "glass", { format, blend: { color: over, alpha: { srcFactor: "zero", dstFactor: "one" } } }, { LEVELS }),
    ]);
    const buffer = (size, usage) => device.createBuffer({ size, usage: usage | GPUBufferUsage.COPY_DST });
    glass.uniforms = buffer(64, GPUBufferUsage.UNIFORM);
    glass.shape = buffer((STEPS + 1) * 16, GPUBufferUsage.UNIFORM);
    device.queue.writeBuffer(glass.shape, 0, table());
    glass.sampler = device.createSampler({ magFilter: "linear", minFilter: "linear" });
    return glass;
  }

  get isActive() { return !this.isPlain && this.panes.length > 0; }

  set(panes, { width, height, ratio }) {
    const { device, look } = this;
    this.panes = pack(panes, width / ratio, height / ratio);
    if (!this.isActive) return;
    if (this.target?.width !== width || this.target?.height !== height) this.#resize(width, height);
    if (!(this.boxes?.size >= this.panes.byteLength)) {
      this.boxes?.destroy();
      this.boxes = device.createBuffer({ size: this.panes.byteLength * 2, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST });
      this.groups = null;
    }
    device.queue.writeBuffer(this.boxes, 0, this.panes);
    const soft = this.levels = Math.min(Math.max(Math.round(softness(BLUR * ratio)), 2), LEVELS);
    device.queue.writeBuffer(this.uniforms, 0, new Float32Array([
      width, height, this.small.width * 4, this.small.height * 4,
      ratio, soft, softness(EDGE_BLUR * ratio), 4 * 2 ** this.levels,
      ...look.tint,
      look.ceiling, 0, 0, 0,
    ]));
  }

  #resize(width, height) {
    const { device, format } = this, { RENDER_ATTACHMENT, TEXTURE_BINDING, COPY_DST } = GPUTextureUsage;
    this.target?.destroy();
    this.small?.destroy();
    this.target = device.createTexture({ size: [width, height], format, viewFormats: [`${format}-srgb`], usage: RENDER_ATTACHMENT | TEXTURE_BINDING | COPY_DST });
    // Its size divides by two all the way down, so that a pixel of the canvas is at the same place in each.
    const size = [width, height].map((side) => Math.ceil(side / 2 ** LEVELS) * 2 ** (LEVELS - 2));
    this.small = device.createTexture({ size, format: "rgba16float", mipLevelCount: LEVELS - 1, usage: RENDER_ATTACHMENT | TEXTURE_BINDING });
    this.groups = null;
  }

  #bind() {
    const { device, target, small, sampler } = this;
    const group = (pipeline, resources) => device.createBindGroup({ layout: pipeline.getBindGroupLayout(0), entries: Object.entries(resources).map(([binding, resource]) => ({ binding: +binding, resource })) });
    const common = { 0: { buffer: this.uniforms }, 1: { buffer: this.boxes } }, lit = target.createView({ format: `${target.format}-srgb` });
    this.views = Array.from({ length: LEVELS - 1 }, (_, baseMipLevel) => small.createView({ baseMipLevel, mipLevelCount: 1 }));
    this.groups = {
      copy: group(this.copy, { 2: target.createView() }),
      halve: this.views.map((_, i) => group(i ? this.halve : this.quarter, { ...common, 2: i ? this.views[i - 1] : lit, 4: sampler })),
      lens: group(this.lens, { ...common, 2: lit, 3: small.createView(), 4: sampler, 5: { buffer: this.shape } }),
    };
  }

  /** From target to a view of the canvas. */
  draw(encoder, view, timestampWrites) {
    if (!this.groups) this.#bind();
    const count = this.panes.length / 8, { groups, levels } = this;
    const run = (view, steps, times) => {
      const pass = encoder.beginRenderPass({ colorAttachments: [{ view, loadOp: "clear", storeOp: "store", clearValue: [0, 0, 0, 1] }], ...(times && { timestampWrites: times }) });
      for (const [pipeline, group, instances] of steps) {
        pass.setPipeline(pipeline);
        pass.setBindGroup(0, group);
        pass.draw(4, instances);
      }
      pass.end();
    };
    for (let i = 0; i < levels - 1; ++i) run(this.views[i], [[i ? this.halve : this.quarter, groups.halve[i], count]]);
    run(view, [[this.copy, groups.copy, 1], [this.lens, groups.lens, count]], timestampWrites);
  }
}

/** Calls back now, and again when it changes, with whether the page's panes are to be solid. */
export function watchPlain(onChange) {
  const asked = ["(prefers-reduced-transparency: reduce)", "(prefers-contrast: more)", "(forced-colors: active)"].map((query) => matchMedia(query));
  const tell = () => onChange(asked.some((query) => query.matches));
  for (const query of asked) query.addEventListener("change", tell);
  tell();
}
