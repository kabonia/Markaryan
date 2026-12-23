// Проверка файла GLB (glTF 2.0) и то, что страница говорит о модели словами: размеры в метрах, есть ли крыша или потолок.
// Читается только описание (JSON) в начале файла — вершины остаются на диске.
import fs from 'node:fs';

const MAX_JSON = 24 * 1024 * 1024;
const MAX_NODES = 60_000;
/** Сколько узлов, частей и ссылок на узлы разбираем: описание приходит в чужом файле, а сервер один на всех.
 *  Одна сетка из тысяч частей на тысячах узлов — это миллионы шагов при файле в сотню килобайт. */
const MAX_STEPS = 200_000;
const list = (value) => (Array.isArray(value) ? value : []);
const GLTF = 0x46546c67, JSON_CHUNK = 0x4e4f534a, BIN_CHUNK = 0x004e4942;

/** Что за часть по имени узла: SceneKit и USD дописывают к одинаковым именам «_1», «_2». */
const NAMES = {
  roof: /^(?:roof|крыша|кровля)(?:[\s_.\-:].*|\d*)$/i,
  ceiling: /^ceiling(?:[\s_.\-:].*|\d*)$/i,
  floor: /^floor(?:[\s_.\-:]\d+)*$/i,
  wall: /^wall(?:[\s_.\-:]\d+)*$/i,
  ground: /^(?:lawn|terrain|meadow|hsite)(?:[\s_.\-:].*|\d*)$/i,
};
const partOf = (name) => { const word = typeof name === 'string' ? name.slice(0, 120) : ''; return Object.keys(NAMES).find((part) => NAMES[part].test(word)) || null; };
/** Числа из чужого файла: ровно столько, сколько нужно, и настоящие; иначе — запасные. */
const numbers = (value, count, spare) => (Array.isArray(value) && value.length === count && value.every(Number.isFinite) ? value : spare);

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
  const matrix = numbers(node.matrix, 16, null);
  if (matrix) return matrix;
  const [x, y, z, w] = numbers(node.rotation, 4, [0, 0, 0, 1]), [a, b, c] = numbers(node.scale, 3, [1, 1, 1]), [tx, ty, tz] = numbers(node.translation, 3, [0, 0, 0]);
  return [(1 - 2 * (y * y + z * z)) * a, 2 * (x * y + z * w) * a, 2 * (x * z - y * w) * a, 0,
    2 * (x * y - z * w) * b, (1 - 2 * (x * x + z * z)) * b, 2 * (y * z + x * w) * b, 0,
    2 * (x * z + y * w) * c, 2 * (y * z - x * w) * c, (1 - 2 * (x * x + y * y)) * c, 0, tx, ty, tz, 1];
}
const empty = () => ({ min: [Infinity, Infinity, Infinity], max: [-Infinity, -Infinity, -Infinity] });
/** Коробка части после поворота и сдвига: по осям, без перебора восьми углов. */
function placed(m, lo, hi) {
  const min = [m[12], m[13], m[14]], max = [m[12], m[13], m[14]];
  for (let c = 0; c < 3; c++) for (let r = 0; r < 3; r++) {
    const a = m[c * 4 + r] * lo[c], b = m[c * 4 + r] * hi[c];
    min[r] += Math.min(a, b); max[r] += Math.max(a, b);
  }
  return { min, max };
}
function grow(box, one) {
  for (let r = 0; r < 3; r++) { box.min[r] = Math.min(box.min[r], one.min[r]); box.max[r] = Math.max(box.max[r], one.max[r]); }
}
const finite = (box) => [...box.min, ...box.max].every(Number.isFinite);
const round = (values) => values.map((v) => Math.round(v * 1000) / 1000);

/**
 * Коробка модели в метрах и её части. У комнаты длина и ширина — по полу (размер от стены до стены, а не с толщиной стен),
 * а высоты нет, если стены срезаны, чтобы внутрь было видно: высота среза — не высота потолка.
 * Слишком длинное или испорченное описание — null: страница живёт и без размеров.
 */
export function measure(gltf) {
  const all = empty(), floor = empty(), solid = empty(), house = empty();
  const parts = new Set();
  const accessor = (index) => (Number.isInteger(index) ? gltf.accessors?.[index] : null);
  let triangles = 0, seen = 0, left = MAX_STEPS;
  const visit = (index, parent, inherited, depth) => {
    const node = Number.isInteger(index) ? gltf.nodes[index] : null;
    if (!node || depth > 64 || ++seen > MAX_NODES) return;
    const world = multiply(parent, local(node));
    const part = partOf(node.name) || inherited;
    if (Number.isInteger(node.mesh)) {
      const mesh = gltf.meshes[node.mesh];
      const own = part || partOf(mesh?.name);
      for (const primitive of list(mesh?.primitives)) {
        if (--left < 0) return;
        const points = accessor(primitive?.attributes?.POSITION);
        const lo = numbers(points?.min, 3, null), hi = numbers(points?.max, 3, null);
        if (!lo || !hi) continue;
        if ((primitive.mode ?? 4) === 4) { const count = accessor(primitive.indices)?.count ?? points.count; if (Number.isFinite(count)) triangles += count / 3; }
        const one = placed(world, lo, hi);
        grow(all, one);
        if (own !== 'ground') grow(solid, one);
        if (own !== 'ground' && own !== 'roof') grow(house, one);
        if (own === 'floor') grow(floor, one);
        if (own) parts.add(own);
      }
    }
    for (const child of list(node.children)) {
      if (--left < 0) return;
      visit(child, world, part, depth + 1);
    }
  };
  let roots = gltf.scenes?.[gltf.scene ?? 0]?.nodes;
  if (!Array.isArray(roots)) {
    const children = new Set();
    for (const node of gltf.nodes) for (const child of list(node?.children)) { if (--left < 0) return null; children.add(child); }
    roots = gltf.nodes.map((_, i) => i).filter((i) => !children.has(i));
  }
  for (const root of roots) { if (--left < 0) return null; visit(root, IDENTITY, null, 0); }
  if (left < 0 || !finite(all) || triangles < 1) return null;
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
