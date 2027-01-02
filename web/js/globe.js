import { COLUMNS, ROWS } from "./fields.js";
import { landMap, mapPoints } from "./map.js";
import { RAMP_SIZE, ramp } from "./layers.js";
import { Looks } from "./look/looks.js";
import { colored } from "./look/palettes.js";
import { firstLook } from "./look/start.js";
import { DEFAULTS, LOOKS, showsLights } from "./look/style.js";

const COAST_WIDTH = 1.1;   // CSS pixels
const RADIANS = Math.PI / 180;

async function read(path) {
  const reply = await fetch(path);
  if (!reply.ok) throw new Error(`${path}: ${reply.status}`);
  return reply;
}

/** Draws the app's globe on a canvas with WebGPU. */
export class Globe {
  look = firstLook();   // { theme, palette, globe, borderWidth, hasSun }, as last made ready. The tables are in js/look/style.js
  colors = null;   // the ramp in use, as ramp() gives it
  #post = null;
  #wanted = this.look;
  #base = null;   // the layer as layers.js has it

  /** Resolves when the new look is what the next frame is drawn with. What it needs is made first, and until then the old look stays.
   *  If that fails it rejects, and the old look stays for good. One that was overtaken by another choice resolves and changes nothing. */
  async setLook(look) {
    const wanted = (this.#wanted = { ...this.#wanted, ...look });
    try {
      await Promise.all([this.looks.ready(wanted), showsLights(wanted) && this.#loadLights()]);
    } catch (error) {
      if (this.#wanted !== wanted) return;
      this.#wanted = this.look;
      throw error;
    }
    if (this.#wanted !== wanted) return;
    this.look = wanted;
    if (this.#base) this.setLayer(this.#base);
    // The city lights are most of the memory, so they go while nothing shows them.
    if (!showsLights(wanted)) { this.earth?.destroy(); this.earth = null; }
  }

  /** A last pass between the globe and the screen, or null: { prepare({ width, height, ratio }), isActive, target, draw(encoder, view) }. Before each frame
   *  it is told the canvas's size in pixels. If it is active then, the globe is drawn into its texture `target`, of that size and the canvas's format,
   *  and its draw() puts that on the view of the canvas. Otherwise the globe is drawn straight to the screen. */
  setPost(pass) { this.#post = pass; }
  get hasPost() { return !!this.#post; }
  isPosted = false;   // whether the last frame went through it

  /** Null if this browser has no WebGPU. */
  static async make(canvas) {
    const adapter = await navigator.gpu?.requestAdapter(), device = await adapter?.requestDevice().catch(() => null);
    const context = device && canvas.getContext("webgpu");
    if (!context) return null;
    const globe = new Globe();
    Object.assign(globe, { canvas, device, context, format: navigator.gpu.getPreferredCanvasFormat() });
    context.configure({ device, format: globe.format, alphaMode: "opaque" });
    await globe.load();
    return globe;
  }

  async load() {
    const { device } = this;
    const text = (name) => read(`shaders/${name}.wgsl`).then((r) => r.text());
    const [common, globe, borders, mips, rings, lines] = await Promise.all([
      text("common"), text("globe"), text("borders"), text("mips"),
      read("resources/land-50m.bin").then((r) => r.arrayBuffer()), read("resources/borders-50m.bin").then((r) => r.arrayBuffer()),
      showsLights(this.look) && this.#readLights(),
    ]);
    const module = (code) => device.createShaderModule({ code });
    this.globeCode = module(common + globe);
    this.mipCode = module(mips);
    const borderCode = module(common + borders);

    const pipeline = (CLOSE, IS_COAST, writeMask) => device.createRenderPipeline({
      layout: "auto", vertex: { module: borderCode, constants: { CLOSE, IS_COAST } }, primitive: { topology: "triangle-strip" },
      fragment: { module: borderCode, constants: { IS_COAST }, targets: [{ format: "rg8unorm", writeMask, blend: Object.fromEntries(["color", "alpha"].map((k) => [k, { operation: "max", srcFactor: "one", dstFactor: "one" }])) }] },
    });
    const both = GPUShaderStage.VERTEX | GPUShaderStage.FRAGMENT, F = GPUShaderStage.FRAGMENT, texture = {};
    this.bindings = device.createBindGroupLayout({ entries: [
      { binding: 0, visibility: both, buffer: {} }, ...[1, 2, 3, 4, 5].map((binding) => ({ binding, visibility: F, texture })),
      { binding: 6, visibility: F, buffer: {} }, { binding: 7, visibility: F, sampler: {} }, { binding: 8, visibility: F, sampler: {} },
      ...[9, 10, 11].map((binding) => ({ binding, visibility: F, texture })),
    ] });
    // For the whole globe and for a closer one, one for each kind of scale, so that no choice of layer waits for a shader.
    this.pipelines = await Promise.all([0, 1, 2, 3, 4, 5].map((i) => ({ CLOSE: +(i > 2), SCALE: i % 3 })).map((constants) => device.createRenderPipelineAsync({
      layout: device.createPipelineLayout({ bindGroupLayouts: [this.bindings] }), vertex: { module: this.globeCode },
      fragment: { module: this.globeCode, constants, targets: [{ format: this.format }] },
    })));

    this.looks = new Looks({ device, format: this.format, bindings: this.bindings, code: async () => common + globe + await text("look") });
    const isReady = this.looks.ready(this.look).then(() => true, () => false);

    const around = { addressModeU: "repeat", magFilter: "linear", minFilter: "linear", mipmapFilter: "linear" };
    this.plain = device.createSampler(around);
    this.wide = device.createSampler({ ...around, maxAnisotropy: 8 });
    const uniform = (size) => device.createBuffer({ size, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
    this.uniforms = uniform(112);
    this.ramp = uniform(RAMP_SIZE * 16);
    this.empty = this.makeTexture("r16float", 1, 1);   // in place of a field that is not there
    this.still = this.makeTexture("rg16float", 1, 1);

    const { RED, GREEN } = GPUColorWrite;
    [this.borders, this.coasts] = [[lines, pipeline(0, 0, RED), pipeline(1, 0, RED)], [rings, null, pipeline(1, 1, GREEN)]].map(([file, ...pipelines]) => {
      const points = mapPoints(file), buffer = device.createBuffer({ size: file.byteLength, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST });
      device.queue.writeBuffer(buffer, 0, points);
      const entries = [this.uniforms, buffer].map((buffer, binding) => ({ binding, resource: { buffer } }));
      return { segments: points.length / 2 - 1, looks: pipelines.map((pipeline) => pipeline && { pipeline, group: device.createBindGroup({ layout: pipeline.getBindGroupLayout(0), entries }) }) };
    });

    // As the app: one texel of city lights per pixel at the middle of the widest globe is enough, and the land map is half that.
    const widest = Math.max(Math.min(screen.width, screen.height), Math.min(innerWidth, innerHeight)) * devicePixelRatio;
    const width = Math.min(Math.max(Math.floor(widest * Math.PI), 4096), 8192) & ~3, land = [width / 2, width / 4];
    this.lightsWidth = width;
    if (showsLights(this.look)) await this.#loadLights();
    this.land = this.makeTexture("r8unorm", ...land, true);
    device.queue.writeTexture({ texture: this.land }, landMap(mapPoints(rings), ...land), { bytesPerRow: land[0] }, land);
    this.halve(this.land);
    // A look that this browser refuses must not keep the page shut.
    if (!(await isReady)) {
      this.look = this.#wanted = DEFAULTS;
      await this.#loadLights();
    }
  }

  /** The picture of the city lights, read once at a time. */
  #readLights() { return (this.picture ??= read("resources/black-marble-2016.jpg").then((r) => r.blob()).catch((error) => { this.picture = null; throw error; })); }
  #loadLights() {
    return (this.loading ??= this.earth ? null : (async () => {
      const width = this.lightsWidth, image = await createImageBitmap(await this.#readLights(), { resizeWidth: width, resizeHeight: width / 2, resizeQuality: "high" });
      const earth = this.makeTexture("rgba8unorm-srgb", width, width / 2, true);
      this.device.queue.copyExternalImageToTexture({ source: image }, { texture: earth }, [width, width / 2]);
      image.close();
      this.halve(earth);
      if (showsLights(this.#wanted)) this.earth = earth;
      else earth.destroy();
    })().finally(() => { this.loading = this.picture = null; }));
  }

  makeTexture(format, width, height, hasMips = false) {
    return this.device.createTexture({
      format, size: [width, height], mipLevelCount: hasMips ? Math.floor(Math.log2(Math.max(width, height))) + 1 : 1,
      usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST | (hasMips ? GPUTextureUsage.RENDER_ATTACHMENT : 0),
    });
  }

  halve(texture) {
    const { device } = this, encoder = device.createCommandEncoder();
    const pipeline = device.createRenderPipeline({ layout: "auto", vertex: { module: this.mipCode }, fragment: { module: this.mipCode, targets: [{ format: texture.format }] } });
    for (let level = 1; level < texture.mipLevelCount; ++level) {
      const view = (baseMipLevel) => texture.createView({ baseMipLevel, mipLevelCount: 1 });
      const pass = encoder.beginRenderPass({ colorAttachments: [{ view: view(level), loadOp: "clear", storeOp: "store" }] });
      pass.setPipeline(pipeline);
      pass.setBindGroup(0, device.createBindGroup({ layout: pipeline.getBindGroupLayout(0), entries: [{ binding: 0, resource: view(level - 1) }, { binding: 1, resource: this.plain }] }));
      pass.draw(3);
      pass.end();
    }
    device.queue.submit([encoder.finish()]);
  }

  /** A field as it is in its file. */
  upload(bytes) {
    const texture = this.makeTexture("r16float", COLUMNS, ROWS);
    this.device.queue.writeTexture({ texture }, bytes, { bytesPerRow: COLUMNS * 2 }, [COLUMNS, ROWS]);
    return texture;
  }

  /** Movement as salt_motion gives it, east and north, for every other column and row. */
  uploadMotion(bytes) {
    const size = [COLUMNS / 2, (ROWS + 1) / 2], texture = this.makeTexture("rg16float", ...size);
    this.device.queue.writeTexture({ texture }, bytes, { bytesPerRow: size[0] * 4 }, size);
    return texture;
  }

  setLayer(layer) {
    this.#base = layer;
    this.layer = layer = colored(LOOKS[this.look.theme].isDay, this.look.palette, layer);
    this.colors = ramp(layer);
    this.device.queue.writeBuffer(this.ramp, 0, this.colors);
  }

  resize(width, height) {
    [this.canvas.width, this.canvas.height] = [Math.max(width, 1), Math.max(height, 1)];
    this.lines?.destroy();
    this.lines = this.device.createTexture({ format: "rg8unorm", size: [this.canvas.width, this.canvas.height], usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.RENDER_ATTACHMENT });
  }

  /** Textures a and b may be null, and then there is only the globe. Without motion nothing moves between them. center and radius are in pixels of the canvas,
   *  distance and reach as in camera.js, and zoom is 1 for the whole globe. sun is where it is overhead, { longitude, latitude }, or null. */
  draw({ sun = null, opacity = 1, a, b, motion, before, after, between, longitude, latitude, center, radius, distance, reach, zoom, pixelRatio }) {
    const { device, layer, canvas } = this, hasField = a && b, isClose = +(zoom > 1), { page, border } = LOOKS[this.look.theme], drawnCoast = Math.min(Math.max(zoom - 1, 0), 1);
    device.queue.writeBuffer(this.uniforms, 0, new Float32Array([
      ...center, radius, longitude * RADIANS,
      latitude * RADIANS, between, hasField ? 1 : 0, 0,
      ...layer.beyond, layer.beyondRate,
      ...border,
      canvas.width, canvas.height, this.look.borderWidth * pixelRatio, layer.top,
      layer.bottom, distance, reach, zoom, drawnCoast, COAST_WIDTH * pixelRatio,
    ]));
    const encoder = device.createCommandEncoder(), onto = (texture) => ({ colorAttachments: [{ view: texture.createView(), loadOp: "clear", storeOp: "store", clearValue: [...page, 1] }] });
    const lines = encoder.beginRenderPass({ colorAttachments: [{ ...onto(this.lines).colorAttachments[0], clearValue: [0, 0, 0, 0] }] });
    for (const { looks, segments } of [this.look.borderWidth > 0 && this.borders, isClose && this.coasts].filter(Boolean)) {
      lines.setPipeline(looks[isClose].pipeline);
      lines.setBindGroup(0, looks[isClose].group);
      lines.draw(4, segments);
    }
    lines.end();

    const view = (texture) => texture.createView();
    const views = [this.earth ?? this.still, this.land, this.lines, hasField ? a : this.empty, hasField ? b : this.empty].map(view), moves = [motion, before, after].map((t) => view(t ?? this.still));
    const resources = [{ buffer: this.uniforms }, ...views, { buffer: this.ramp }, this.wide, this.plain, ...moves];
    const screen = this.context.getCurrentTexture();
    // While the canvas itself fades the glass would fade with it, so then the page's own panes are there.
    if (opacity === 1) this.#post?.prepare({ width: canvas.width, height: canvas.height, ratio: pixelRatio });
    const post = opacity === 1 && this.#post?.isActive ? this.#post : null;
    this.isPosted = !!post;
    const pass = encoder.beginRenderPass(onto(post ? post.target : screen));
    const other = this.looks.pipeline(this.look, sun, isClose, layer.scale);
    // The globe and its glow. Nothing else of the page is drawn, unless another look does, whose page is not black.
    const glow = radius * 1.25, [x, y] = center.map((c) => Math.max(Math.floor(c - glow), 0));
    const [right, bottom] = [Math.min(Math.ceil(center[0] + glow), canvas.width), Math.min(Math.ceil(center[1] + glow), canvas.height)];
    if (!other) pass.setScissorRect(x, y, Math.max(right - x, 0), Math.max(bottom - y, 0));
    else {
      this.looks.write(this.look, sun, longitude);
      pass.setBindGroup(1, this.looks.group);
    }
    pass.setPipeline(other ?? this.pipelines[isClose * 3 + layer.scale]);
    pass.setBindGroup(0, device.createBindGroup({ layout: this.bindings, entries: resources.map((resource, binding) => ({ binding, resource })) }));
    pass.draw(3);
    pass.end();
    post?.draw(encoder, screen.createView());
    device.queue.submit([encoder.finish()]);
  }
}
