// Образцы GLB для тестов и показа — той же сборки, что выгружает приложение (GLBExport.swift): положение запечено в
// вершины, у каждой отделки свой материал, картинки внутри файла, имена узлов — части комнаты и дома.
import zlib from 'node:zlib';

/** Картинка PNG из функции цвета (x, y) → [r, g, b]. */
export function png(width, height, color) {
  const raw = Buffer.alloc((width * 3 + 1) * height);
  for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) raw.set(color(x, y).map((v) => Math.max(0, Math.min(255, Math.round(v)))), y * (width * 3 + 1) + 1 + x * 3);
  const chunk = (name, data) => {
    const body = Buffer.concat([Buffer.from(name), data]), out = Buffer.alloc(8);
    out.writeUInt32BE(data.length, 0); out.writeUInt32BE(zlib.crc32(body), 4);
    return Buffer.concat([out.subarray(0, 4), body, out.subarray(4)]);
  };
  const head = Buffer.alloc(13);
  head.writeUInt32BE(width, 0); head.writeUInt32BE(height, 4); head.set([8, 2, 0, 0, 0], 8);
  return Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), chunk('IHDR', head), chunk('IDAT', zlib.deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]);
}

const linear = (hex) => [16, 8, 0].map((s) => ((hex >> s) & 255) / 255).map((v) => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4));

export class Sample {
  bin = []; length = 0; json = { asset: { version: '2.0', generator: 'sample' }, scene: 0, scenes: [{ nodes: [] }], nodes: [], meshes: [], materials: [], accessors: [], bufferViews: [], textures: [], images: [], samplers: [] };
  view(data) {
    while (this.length % 4) { this.bin.push(Buffer.alloc(1)); this.length += 1; }
    this.json.bufferViews.push({ buffer: 0, byteOffset: this.length, byteLength: data.length });
    this.bin.push(data); this.length += data.length;
    return this.json.bufferViews.length - 1;
  }
  accessor(array, type, extra = {}) {
    const size = { SCALAR: 1, VEC2: 2, VEC3: 3 }[type];
    this.json.accessors.push({ bufferView: this.view(Buffer.from(array.buffer, array.byteOffset, array.byteLength)), componentType: array instanceof Uint32Array ? 5125 : 5126, count: array.length / size, type, ...extra });
    return this.json.accessors.length - 1;
  }
  material(hex, { rough = 0.85, metal = 0, alpha = 1, picture = null, unlit = false, both = false } = {}) {
    const [r, g, b] = linear(hex), pbr = { baseColorFactor: [r, g, b, alpha], metallicFactor: metal, roughnessFactor: rough };
    if (picture) {
      this.json.images.push({ bufferView: this.view(picture), mimeType: 'image/png' });
      this.json.samplers.push({ magFilter: 9729, minFilter: 9987, wrapS: 10497, wrapT: 10497 });
      this.json.textures.push({ source: this.json.images.length - 1, sampler: this.json.samplers.length - 1 });
      pbr.baseColorTexture = { index: this.json.textures.length - 1 };
    }
    this.json.materials.push({ pbrMetallicRoughness: pbr, ...(alpha < 1 ? { alphaMode: 'BLEND' } : {}), ...(both ? { doubleSided: true } : {}), ...(unlit ? { extensions: { KHR_materials_unlit: {} } } : {}) });
    if (unlit) this.json.extensionsUsed = ['KHR_materials_unlit'];
    return this.json.materials.length - 1;
  }
  /** Треугольники как есть: точки, нормали, координаты картинки (на метр), цвета. */
  mesh(name, material, positions, normals, indices, uvs = null, colors = null) {
    const low = [Infinity, Infinity, Infinity], high = [-Infinity, -Infinity, -Infinity];
    positions.forEach((v, i) => { low[i % 3] = Math.min(low[i % 3], v); high[i % 3] = Math.max(high[i % 3], v); });
    const attributes = { POSITION: this.accessor(new Float32Array(positions), 'VEC3', { min: low, max: high }), NORMAL: this.accessor(new Float32Array(normals), 'VEC3') };
    if (uvs) attributes.TEXCOORD_0 = this.accessor(new Float32Array(uvs), 'VEC2');
    if (colors) attributes.COLOR_0 = this.accessor(new Float32Array(colors), 'VEC3');
    this.json.meshes.push({ name, primitives: [{ attributes, indices: this.accessor(new Uint32Array(indices), 'SCALAR'), material, mode: 4 }] });
    this.json.nodes.push({ mesh: this.json.meshes.length - 1, name });
    this.json.scenes[0].nodes.push(this.json.nodes.length - 1);
    return this;
  }
  /** Брусок от угла до угла, в метрах. */
  box(name, material, [x0, y0, z0], [x1, y1, z1]) {
    const p = [], n = [], t = [], index = [];
    const side = (corners, normal, uv) => { const b = p.length / 3; corners.forEach((c, i) => { p.push(...c); n.push(...normal); t.push(...uv[i]); }); index.push(b, b + 1, b + 2, b, b + 2, b + 3); };
    const flat = (u, v) => [[0, 0], [u, 0], [u, v], [0, v]], w = x1 - x0, h = y1 - y0, d = z1 - z0;
    side([[x0, y0, z1], [x1, y0, z1], [x1, y1, z1], [x0, y1, z1]], [0, 0, 1], flat(w, h));
    side([[x1, y0, z0], [x0, y0, z0], [x0, y1, z0], [x1, y1, z0]], [0, 0, -1], flat(w, h));
    side([[x1, y0, z1], [x1, y0, z0], [x1, y1, z0], [x1, y1, z1]], [1, 0, 0], flat(d, h));
    side([[x0, y0, z0], [x0, y0, z1], [x0, y1, z1], [x0, y1, z0]], [-1, 0, 0], flat(d, h));
    side([[x0, y1, z1], [x1, y1, z1], [x1, y1, z0], [x0, y1, z0]], [0, 1, 0], flat(w, d));
    side([[x0, y0, z0], [x1, y0, z0], [x1, y0, z1], [x0, y0, z1]], [0, -1, 0], flat(w, d));
    return this.mesh(name, material, p, n, index, t);
  }
  /** Скруглённая мягкая мебель и лампы: шар или бочонок. */
  ball(name, material, [cx, cy, cz], [rx, ry, rz], colors = null, steps = 28) {
    const p = [], n = [], c = [], index = [];
    for (let i = 0; i <= steps; i++) for (let j = 0; j <= steps * 2; j++) {
      const a = Math.PI * i / steps, b = Math.PI * j / steps, d = [Math.sin(a) * Math.cos(b), Math.cos(a), Math.sin(a) * Math.sin(b)];
      p.push(cx + d[0] * rx, cy + d[1] * ry, cz + d[2] * rz);
      const m = [d[0] / rx, d[1] / ry, d[2] / rz], l = Math.hypot(...m); n.push(...m.map((v) => v / l));
      if (colors) c.push(...colors(d));
      if (i < steps && j < steps * 2) { const q = i * (steps * 2 + 1) + j, r = q + steps * 2 + 1; index.push(q, q + 1, r, q + 1, r + 1, r); }
    }
    return this.mesh(name, material, p, n, index, null, colors ? c : null);
  }
  bytes() {
    while (this.length % 4) { this.bin.push(Buffer.alloc(1)); this.length += 1; }
    this.json.buffers = [{ byteLength: this.length }];
    for (const key of ['textures', 'images', 'samplers']) if (!this.json[key].length) delete this.json[key];
    let text = Buffer.from(JSON.stringify(this.json));
    text = Buffer.concat([text, Buffer.alloc((4 - (text.length % 4)) % 4, 0x20)]);
    const head = Buffer.alloc(20), next = Buffer.alloc(8);
    head.writeUInt32LE(0x46546c67, 0); head.writeUInt32LE(2, 4); head.writeUInt32LE(28 + text.length + this.length, 8); head.writeUInt32LE(text.length, 12); head.writeUInt32LE(0x4e4f534a, 16);
    next.writeUInt32LE(this.length, 0); next.writeUInt32LE(0x004e4942, 4);
    return Buffer.concat([head, text, next, ...this.bin]);
  }
}

const noise = (x, y) => { const v = Math.sin(x * 12.9898 + y * 78.233) * 43758.5453; return v - Math.floor(v); };
const planks = () => png(512, 512, (x, y) => {
  const row = Math.floor(y / 64), shift = row * 173, board = Math.floor((x + shift) / 256), seam = y % 64 < 2 || (x + shift) % 256 < 2;
  const grain = Math.sin((y + noise(board, row) * 60) * 0.9 + Math.sin(x * 0.02) * 2) * 5 + noise(x >> 3, y) * 6, tone = (noise(board, row * 7) - 0.5) * 26;
  return seam ? [112, 84, 56] : [186 + tone + grain, 146 + tone + grain, 102 + tone * 0.8 + grain];
});

/** Комната 4,20 × 3,40 м, как её выгружает приложение: стены срезаны, пол — доски, мебель, окно со стеклом. */
export function room() {
  const s = new Sample();
  const wall = s.material(0xefeae0, { rough: 0.92 }), floor = s.material(0xffffff, { rough: 0.52, picture: planks() }), white = s.material(0xf7f7f5, { rough: 0.5 });
  const sofa = s.material(0x5d6b5e, { rough: 0.95 }), cushion = s.material(0xd9a441, { rough: 0.95 }), oak = s.material(0xb98a57, { rough: 0.6 }), rug = s.material(0xd8d2c4, { rough: 1 });
  const metal = s.material(0x2a2c2f, { rough: 0.35, metal: 0.8 }), glass = s.material(0xbfe0ea, { rough: 0.05, alpha: 0.35 }), green = s.material(0x4f7a3f, { rough: 0.9 }), pot = s.material(0xd9d6cf, { rough: 0.7 });
  const w = 4.2, d = 3.4, h = 1.22, t = 0.12;
  s.box('floor', floor, [0, -0.04, 0], [w, 0, d]);
  s.box('wall', wall, [-t, -0.04, -t], [w + t, h, 0]).box('wall', wall, [-t, -0.04, d], [2.9, h, d + t]).box('wall', wall, [3.8, -0.04, d], [w + t, h, d + t]);
  s.box('wall', wall, [-t, -0.04, 0], [0, 0.8, d]).box('wall', wall, [-t, 0.8, 0], [0, h, 0.7]).box('wall', wall, [-t, 0.8, 2.6], [0, h, d]).box('wall', wall, [w, -0.04, 0], [w + t, h, d]);
  s.box('frame', white, [-0.09, 0.8, 0.7], [-0.03, 0.85, 2.6]).box('glass', glass, [-0.07, 0.85, 0.7], [-0.05, h, 2.6]);
  s.box('trim', white, [0, 0, 0], [w, 0.07, 0.015]).box('trim', white, [0, 0, 0], [0.015, 0.07, d]).box('trim', white, [w - 0.015, 0, 0], [w, 0.07, d]);
  s.box('decor-0', rug, [1.0, 0, 0.9], [3.2, 0.012, 2.5]);
  s.box('furniture-0', sofa, [0.9, 0.08, 0.06], [3.1, 0.42, 0.95]).box('furniture-0', sofa, [0.9, 0.42, 0.06], [3.1, 0.82, 0.28]).box('furniture-0', sofa, [0.72, 0.08, 0.06], [0.92, 0.6, 0.95]).box('furniture-0', sofa, [3.08, 0.08, 0.06], [3.28, 0.6, 0.95]);
  s.ball('furniture-0', cushion, [1.25, 0.58, 0.36], [0.22, 0.2, 0.1]).ball('furniture-0', rug, [2.72, 0.58, 0.36], [0.22, 0.2, 0.1]);
  s.box('furniture-1', oak, [1.45, 0.36, 1.35], [2.55, 0.4, 1.95]);
  for (const [x, z] of [[1.5, 1.4], [2.46, 1.4], [1.5, 1.86], [2.46, 1.86]]) s.box('furniture-1', metal, [x, 0, z], [x + 0.04, 0.36, z + 0.04]);
  s.box('furniture-2', oak, [1.2, 0.12, 3.02], [2.8, 0.5, 3.38]).box('furniture-2', metal, [1.35, 0.62, 3.3], [2.65, 1.2, 3.34]);
  s.ball('decor-1', green, [3.75, 0.85, 0.42], [0.3, 0.42, 0.3]).box('decor-1', pot, [3.6, 0, 0.27], [3.9, 0.38, 0.57]);
  s.box('lamp', metal, [0.35, 0, 0.35], [0.38, 1.4, 0.38]).ball('lamp', s.material(0xfff3d6, { unlit: true }), [0.365, 1.45, 0.365], [0.16, 0.12, 0.16]);
  return s.bytes();
}

/** Дом с крышей: крышу можно снять, внутри — комнаты; вокруг — земля, она в размеры дома не входит. */
export function house() {
  const s = new Sample();
  const facade = s.material(0xf0ece2, { rough: 0.95 }), roof = s.material(0x4a4d52, { rough: 0.7 }), base = s.material(0x8b8780, { rough: 1 }), grass = s.material(0x9aa77c, { rough: 1 }), oak = s.material(0xc9a06b), glass = s.material(0x9cc3d2, { rough: 0.08, alpha: 0.5 }), door = s.material(0x6b4a2f);
  s.box('lawn', grass, [-9, -0.3, -8], [19, -0.02, 16]);
  s.box(null, base, [-0.1, -0.02, -0.1], [10.1, 0.3, 8.1]).box('floor-1', oak, [0.3, 0.3, 0.3], [9.7, 0.34, 7.7]);
  s.box('facade', facade, [0, 0.3, 0], [10, 3.3, 0.3]).box('facade', facade, [0, 0.3, 0], [0.3, 3.3, 8]).box('facade', facade, [9.7, 0.3, 0], [10, 3.3, 8]);
  for (const [a, b] of [[0, 1.4], [3.2, 4.4], [5.4, 6.8], [8.6, 10]]) s.box('facade', facade, [a, 0.3, 7.7], [b, 3.3, 8]);
  for (const [a, b] of [[1.4, 3.2], [6.8, 8.6]]) s.box('facade', facade, [a, 0.3, 7.7], [b, 1.2, 8]).box('facade', facade, [a, 2.7, 7.7], [b, 3.3, 8]).box('glass', glass, [a, 1.2, 7.84], [b, 2.7, 7.86]);
  s.box('facade', facade, [4.4, 2.4, 7.7], [5.4, 3.3, 8]).box('door', door, [4.4, 0.3, 7.8], [5.4, 2.4, 7.88]);
  s.box('partition', facade, [4.6, 0.34, 0.3], [4.72, 3.0, 7.7]).box('partition', facade, [4.72, 0.34, 3.9], [9.7, 3.0, 4.02]);
  // Двускатная крыша со свесами: два ската и фронтоны.
  const [x0, x1, z0, z1, y0, y1] = [-0.5, 10.5, -0.6, 8.6, 3.3, 6.1], m = (z0 + z1) / 2, l = Math.hypot(m - z0, y1 - y0), ny = (m - z0) / l, nz = (y1 - y0) / l;
  s.mesh('roof', roof, [x0, y0, z1, x1, y0, z1, x1, y1, m, x0, y1, m], [0, ny, nz, 0, ny, nz, 0, ny, nz, 0, ny, nz], [0, 1, 2, 0, 2, 3]);
  s.mesh('roof', roof, [x1, y0, z0, x0, y0, z0, x0, y1, m, x1, y1, m], [0, ny, -nz, 0, ny, -nz, 0, ny, -nz, 0, ny, -nz], [0, 1, 2, 0, 2, 3]);
  s.mesh('roof', facade, [x0 + 0.5, y0, z0 + 0.6, x0 + 0.5, y0, z1 - 0.6, x0 + 0.5, y1 - 0.4, m], [-1, 0, 0, -1, 0, 0, -1, 0, 0], [0, 1, 2]);
  s.mesh('roof', facade, [x1 - 0.5, y0, z1 - 0.6, x1 - 0.5, y0, z0 + 0.6, x1 - 0.5, y1 - 0.4, m], [1, 0, 0, 1, 0, 0, 1, 0, 0], [0, 1, 2]);
  return s.bytes();
}

/** Предмет, снятый камерой: цвета в вершинах, без имён частей. */
export function item() {
  const s = new Sample();
  const clay = s.material(0xffffff, { rough: 0.9 });
  s.ball('', clay, [0, 0.31, 0], [0.24, 0.31, 0.24], (d) => { const k = 0.5 + 0.5 * Math.sin(d[1] * 22 + Math.sin(d[0] * 6) * 1.4); return [0.55 + 0.2 * k, 0.22 + 0.2 * k, 0.12 + 0.12 * k]; }, 64);
  return s.bytes();
}
