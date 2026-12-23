// Проверка файла GLB (glTF 2.0) и то, что страница говорит о модели словами: размеры в метрах, есть ли крыша или потолок.
// Читается только описание (JSON) в начале файла — вершины остаются на диске.
import fs from 'node:fs';

const MAX_JSON = 24 * 1024 * 1024;
const MAX_NODES = 60_000;
const GLTF = 0x46546c67, JSON_CHUNK = 0x4e4f534a, BIN_CHUNK = 0x004e4942;

/** Что за часть по имени узла: SceneKit и USD дописывают к одинаковым именам «_1», «_2». */
const NAMES = {
  roof: /^(?:roof|крыша|кровля)(?:[\s_.\-:].*|\d*)$/i,
  ceiling: /^ceiling(?:[\s_.\-:].*|\d*)$/i,
  floor: /^floor(?:[\s_.\-:]\d+)*$/i,
  wall: /^wall(?:[\s_.\-:]\d+)*$/i,
  ground: /^(?:lawn|terrain|meadow|hsite)(?:[\s_.\-:].*|\d*)$/i,
};
const partOf = (name) => Object.keys(NAMES).find((part) => NAMES[part].test(String(name ?? ''))) || null;

/** Описание glTF из файла; не GLB, обрезан или ссылается на чужие файлы — null. */
export function describe(file) {
  const fd = fs.openSync(file, 'r');
  try {
    const total = fs.fstatSync(fd).size;
    const head = Buffer.alloc(20);
    if (total < 28 || fs.readSync(fd, head, 0, 20, 0) !== 20) return null;
    if (head.readUInt32LE(0) !== GLTF || head.readUInt32LE(4) !== 2 || head.readUInt32LE(8) !== total) return null;
    const length = head.readUInt32LE(12);
    if (head.readUInt32LE(16) !== JSON_CHUNK || length < 2 || length > MAX_JSON || 20 + length + 8 > total) return null;
    const text = Buffer.alloc(length);
    fs.readSync(fd, text, 0, length, 20);
    const next = Buffer.alloc(8);
    fs.readSync(fd, next, 0, 8, 20 + length);
    const bin = next.readUInt32LE(4) === BIN_CHUNK ? next.readUInt32LE(0) : -1;
    if (bin < 0 || 28 + length + bin > total) return null;
    const gltf = JSON.parse(text.toString('utf8'));
    return whole(gltf, bin) ? gltf : null;
  } catch { return null; } finally { fs.closeSync(fd); }
}

/** Всё своё — внутри файла: части не выходят за его границы, чужих адресов нет. */
function whole(gltf, bin) {
  const list = (value) => (Array.isArray(value) ? value : []);
  if (!String(gltf?.asset?.version ?? '').startsWith('2')) return false;
  if (!list(gltf.meshes).length || !list(gltf.nodes).length || gltf.nodes.length > MAX_NODES) return false;
  const buffers = list(gltf.buffers);
  if (buffers.length !== 1 || buffers[0].uri || !(buffers[0].byteLength <= bin)) return false;
  if (list(gltf.images).some((image) => image?.uri)) return false;
  return list(gltf.bufferViews).every((view) => (view.buffer ?? 0) === 0 && view.byteLength >= 0 && (view.byteOffset ?? 0) + view.byteLength <= buffers[0].byteLength);
}

// ---------- размеры ----------

const IDENTITY = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1];
function multiply(a, b) {
  const out = new Array(16);
  for (let c = 0; c < 4; c++) for (let r = 0; r < 4; r++) out[c * 4 + r] = a[r] * b[c * 4] + a[4 + r] * b[c * 4 + 1] + a[8 + r] * b[c * 4 + 2] + a[12 + r] * b[c * 4 + 3];
  return out;
}
function local(node) {
  if (Array.isArray(node.matrix) && node.matrix.length === 16) return node.matrix;
  const [x, y, z, w] = node.rotation || [0, 0, 0, 1], [a, b, c] = node.scale || [1, 1, 1], [tx, ty, tz] = node.translation || [0, 0, 0];
  return [(1 - 2 * (y * y + z * z)) * a, 2 * (x * y + z * w) * a, 2 * (x * z - y * w) * a, 0,
    2 * (x * y - z * w) * b, (1 - 2 * (x * x + z * z)) * b, 2 * (y * z + x * w) * b, 0,
    2 * (x * z + y * w) * c, 2 * (y * z - x * w) * c, (1 - 2 * (x * x + y * y)) * c, 0, tx, ty, tz, 1];
}
const empty = () => ({ min: [Infinity, Infinity, Infinity], max: [-Infinity, -Infinity, -Infinity] });
function grow(box, m, lo, hi) {
  for (let corner = 0; corner < 8; corner++) {
    const p = [corner & 1 ? hi[0] : lo[0], corner & 2 ? hi[1] : lo[1], corner & 4 ? hi[2] : lo[2]];
    for (let r = 0; r < 3; r++) {
      const v = m[r] * p[0] + m[4 + r] * p[1] + m[8 + r] * p[2] + m[12 + r];
      box.min[r] = Math.min(box.min[r], v); box.max[r] = Math.max(box.max[r], v);
    }
  }
}
const finite = (box) => [...box.min, ...box.max].every(Number.isFinite);
const round = (values) => values.map((v) => Math.round(v * 1000) / 1000);

/**
 * Коробка модели в метрах и её части. У комнаты длина и ширина — по полу (размер от стены до стены, а не с толщиной стен),
 * а высоты нет, если стены срезаны, чтобы внутрь было видно: высота среза — не высота потолка.
 */
export function measure(gltf) {
  const all = empty(), floor = empty(), solid = empty(), house = empty();
  const parts = new Set();
  let triangles = 0, seen = 0;
  const visit = (index, parent, inherited, depth) => {
    const node = gltf.nodes[index];
    if (!node || depth > 64 || ++seen > MAX_NODES) return;
    const world = multiply(parent, local(node));
    const part = partOf(node.name) || inherited;
    if (Number.isInteger(node.mesh)) {
      const mesh = gltf.meshes[node.mesh];
      const own = part || partOf(mesh?.name);
      for (const primitive of mesh?.primitives || []) {
        const points = gltf.accessors?.[primitive.attributes?.POSITION];
        if (!points?.min || !points?.max) continue;
        if ((primitive.mode ?? 4) === 4) triangles += (gltf.accessors[primitive.indices]?.count ?? points.count) / 3;
        grow(all, world, points.min, points.max);
        if (own !== 'ground') grow(solid, world, points.min, points.max);
        if (own !== 'ground' && own !== 'roof') grow(house, world, points.min, points.max);
        if (own === 'floor') grow(floor, world, points.min, points.max);
        if (own) parts.add(own);
      }
    }
    for (const child of node.children || []) visit(child, world, part, depth + 1);
  };
  const children = new Set(gltf.nodes.flatMap((node) => node.children || []));
  const roots = gltf.scenes?.[gltf.scene ?? 0]?.nodes ?? gltf.nodes.map((_, i) => i).filter((i) => !children.has(i));
  for (const root of roots) visit(root, IDENTITY, null, 0);
  if (!finite(all) || triangles < 1) return null;
  const box = finite(solid) ? solid : all;
  const inside = parts.has('floor') && parts.has('wall') && finite(floor);
  const cut = inside && !parts.has('ceiling') && !parts.has('roof');
  // У дома — по стенам, без свесов крыши; высота — вместе с крышей.
  const plan = inside ? floor : parts.has('roof') && finite(house) ? house : box;
  const flat = { min: [plan.min[0], box.min[1], plan.min[2]], max: [plan.max[0], box.max[1], plan.max[2]] };
  return {
    min: round(flat.min), max: round(flat.max), inside, cut,
    lid: parts.has('roof') ? 'roof' : parts.has('ceiling') ? 'ceiling' : null,
    triangles: Math.round(triangles),
  };
}
