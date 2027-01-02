// The shaders of every look but the first one, made when one is chosen. globe.js draws with them, and keeps its own for Night with City Lights and no sun.
import { GLOBES, LOOKS, ground, isPlain } from "./style.js";
import { toward } from "./sun.js";

const SIZE = 80;   // of the Look in look.wgsl

export class Looks {
  #made = new Map(); #code = null;

  /** bindings is the layout of the globe's own group. code() gives the text of common.wgsl, globe.wgsl and look.wgsl. */
  constructor({ device, format, bindings, code }) {
    Object.assign(this, { device, format, code });
    const own = device.createBindGroupLayout({ entries: [{ binding: 0, visibility: GPUShaderStage.FRAGMENT, buffer: {} }] });
    this.layout = device.createPipelineLayout({ bindGroupLayouts: [bindings, own] });
    this.uniforms = device.createBuffer({ size: SIZE, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
    this.group = device.createBindGroup({ layout: own, entries: [{ binding: 0, resource: { buffer: this.uniforms } }] });
  }

  #key({ theme, globe }, hasSun) {
    const { isDay } = LOOKS[theme];
    return [+isDay, Math.max(Object.keys(GLOBES).indexOf(globe), +isDay), +hasSun].join();   // by day there are no lights
  }
  /** For both distances and the three kinds of scale, so that no choice of layer waits for a shader. */
  async #make(key) {
    this.#code ??= this.code().then((code) => this.device.createShaderModule({ code }), (error) => { this.#code = null; throw error; });
    const module = await this.#code, [DAY, GLOBE, HAS_SUN] = key.split(",").map(Number);
    return Promise.all([0, 1, 2, 3, 4, 5].map((i) => this.device.createRenderPipelineAsync({
      layout: this.layout, vertex: { module, entryPoint: "screenTriangle" },
      fragment: { module, entryPoint: "look_", constants: { CLOSE: +(i > 2), SCALE: i % 3, DAY, GLOBE, HAS_SUN }, targets: [{ format: this.format }] },
    })));
  }
  /** Resolves when this look can be drawn, with a sun too if it may have one. */
  ready(look) {
    return Promise.all([false, ...(look.hasSun && !LOOKS[look.theme].isDay ? [true] : [])].filter((hasSun) => !isPlain(look, hasSun)).map((hasSun) => {
      const key = this.#key(look, hasSun);
      if (!this.#made.has(key)) {
        const one = { pipelines: null };
        one.making = this.#make(key).then((pipelines) => { one.pipelines = pipelines; }, (error) => { this.#made.delete(key); throw error; });
        this.#made.set(key, one);
      }
      return this.#made.get(key).making;
    }));
  }
  /** The pipeline for a frame, or null if it is the globe's own. Without the shaders for a sun there is none. */
  pipeline(look, sun, isClose, scale) {
    const of = (hasSun) => (isPlain(look, hasSun) ? null : this.#made.get(this.#key(look, hasSun))?.pipelines?.[isClose * 3 + scale]);
    return (sun && !LOOKS[look.theme].isDay && of(true)) || of(false);
  }
  /** Tells the shader of this frame's look and sun. longitude is that of the middle of the globe. */
  write(look, sun, longitude) {
    const { page, air, sea, land } = ground(look), data = new Float32Array(SIZE / 4);
    [page, air, sea, land, sun ? toward(sun, longitude) : [0, 0, 1]].forEach((three, i) => data.set(three, i * 4));
    this.device.queue.writeBuffer(this.uniforms, 0, data);
  }
}
