// Двор вокруг любого дома: где терраса, въезд, дорожки, клумбы, забор, деревья. Вход всегда смотрит на +z.
// Всё считается из стен, окон и ворот первого этажа; снятый двор (YARD) подменяет границу, террасу и деревья настоящими.
import { V, YARD, PLOT } from './data.js';
export const WALL = .34;
export const inPoly = (p, q) => { let c = false; for (let i = 0, j = q.length - 1; i < q.length; j = i++) if ((q[i][1] > p[1]) !== (q[j][1] > p[1]) && p[0] < (q[j][0] - q[i][0]) * (p[1] - q[i][1]) / (q[j][1] - q[i][1]) + q[i][0]) c = !c; return c; };
export const lvlHas = (l, p) => !!V.levels[l] && V.levels[l].rooms.some(r => inPoly(p, r.poly));
const G0 = V.levels[0] ? V.levels[0].rooms : [];
const pts = V.levels.flatMap(l => l.rooms.flatMap(r => r.poly)), gp = G0.flatMap(r => r.poly);
const box = L => L.length ? [Math.min(...L.map(p => p[0])), Math.min(...L.map(p => p[1])), Math.max(...L.map(p => p[0])), Math.max(...L.map(p => p[1]))] : [0, 0, 8, 8];
/** габарит дома (все этажи) и первого этажа */
export const HB = box(pts), GB = box(gp);
const isGarage = n => /гараж|garage|garaje|车库/i.test(n);
// отверстия на наружных стенах первого этажа, по сторонам света
const holes = [];
for (const r of G0) for (const f of r.faces) {
  if (f.s) continue; const L = Math.hypot(f.b[0] - f.a[0], f.b[1] - f.a[1]); if (L < .3) continue;
  const u = [(f.b[0] - f.a[0]) / L, (f.b[1] - f.a[1]) / L];
  for (const q of r.open) { const m = [(q.a[0] + q.b[0]) / 2, (q.a[1] + q.b[1]) / 2], along = (m[0] - f.a[0]) * u[0] + (m[1] - f.a[1]) * u[1]; if (Math.abs((m[0] - f.a[0]) * f.o[0] + (m[1] - f.a[1]) * f.o[1]) > .12 || along < -.02 || along > L + .02) continue;
    holes.push({ k: q.k, w: Math.hypot(q.b[0] - q.a[0], q.b[1] - q.a[1]), h: q.h, e: q.e, x0: Math.min(q.a[0], q.b[0]), x1: Math.max(q.a[0], q.b[0]), z0: Math.min(q.a[1], q.b[1]), z1: Math.max(q.a[1], q.b[1]), o: f.o, garage: isGarage(r.name), room: r.name }); }
}
const front = holes.filter(q => q.o[1] > .9), gates = front.filter(q => q.garage && q.k !== 'window' && q.w > 1.7), doors = front.filter(q => q.k !== 'window' && !gates.includes(q));
const door = doors[0] || { x0: (GB[0] + GB[2]) / 2 - .5, x1: (GB[0] + GB[2]) / 2 + .5, z1: GB[3], w: 1 };
const doorX = (door.x0 + door.x1) / 2;
/** передняя стена дома над точкой x (первый этаж) */
export const frontAt = x => { let z = -1e9; for (const r of G0) for (const f of r.faces) if (!f.s && f.o[1] > .9 && Math.min(f.a[0], f.b[0]) - .01 <= x && Math.max(f.a[0], f.b[0]) + .01 >= x) z = Math.max(z, f.a[1]); return z > -1e8 ? z : GB[3]; };
// ——— терраса: вдоль самых широких окон на вход, иначе у двери
const glass = front.filter(q => q.k === 'window' && q.h > 1.5).sort((a, b) => a.x0 - b.x0);
let T = null;
/** двор сняли, а террасы на нём нет: своей не придумываем, у двери – крыльцо */
export const NODECK = !!YARD && YARD.terrace.length < 3;
if (NODECK) { const z = frontAt(doorX) + WALL; T = [doorX - .01, z, doorX + .01, z + 1.4]; }
else if (YARD) { const b = box(YARD.terrace); T = [b[0], b[1], b[2], b[3]]; }
else {
  const run = glass.filter(q => q.h > 1.9 && q.w > 1.2);
  if (run.length) { let best = null, cur = [run[0]]; const flush = () => { const w = cur[cur.length - 1].x1 - cur[0].x0; if (!best || w > best.w) best = { w, x0: cur[0].x0, x1: cur[cur.length - 1].x1 }; }; for (const q of run.slice(1)) { if (q.x0 - cur[cur.length - 1].x1 < 3.2) cur.push(q); else { flush(); cur = [q]; } } flush(); T = [best.x0 - (gates.length ? 3.2 : 1), 0, best.x1 + .4, 0]; }
  else { const q = glass.sort((a, b) => b.w - a.w)[0], x = q ? (q.x0 + q.x1) / 2 : doorX + 3; T = [x - 2.8, 0, x + 2.8, 0]; }
  T[0] = Math.max(T[0], GB[0] - .4, ...gates.map(g => g.x1 + .5)); T[2] = Math.min(Math.max(T[2], T[0] + 4.4), T[0] + 18);
  const zs = []; for (let x = T[0] + .3; x < T[2]; x += .5) zs.push(frontAt(Math.min(Math.max(x, GB[0] + .1), GB[2] - .1))); zs.sort((a, b) => a - b);
  T[1] = zs[Math.floor(zs.length * .7)] + WALL - .2; T[3] = T[1] + (T[2] - T[0] > 9 ? 4.7 : 3.6);
}
export const DECK = T;
// ——— участок: настоящий, если известен, иначе с запасом под постройки
const real = YARD && YARD.poly.length > 2 ? box(YARD.poly) : PLOT.length && !window.LIVE.loosePlot ? box(PLOT) : null;
const P0 = real ? [Math.min(real[0], HB[0] - 2.2), Math.min(real[1], HB[1] - 2.2), Math.max(real[2], HB[2] + 2.2), Math.max(real[3], DECK[3] + 3.2)] : [HB[0] - 7, HB[1] - 7, HB[2] + 23.3, Math.max(HB[3], DECK[3]) + 8.1];
export const PL = P0.map(v => Math.round(v * 100) / 100);
/** улица начинается за передним забором */
export const S = PL[3];
/** линия забора: снятая граница как есть, иначе прямоугольник */
export const RING = real && YARD ? YARD.poly : [[PL[0], PL[1]], [PL[2], PL[1]], [PL[2], S], [PL[0], S]];
export const DRIVE = gates.length ? [Math.min(...gates.map(g => g.x0)) - .3, Math.max(...gates.map(g => g.z1)) + .3, Math.max(...gates.map(g => g.x1)) + .3, S] : !YARD && PL[2] - PL[0] > 20 ? [HB[0] - 5.9, S - 7, HB[0] - .7, S] : null;
if (DRIVE && gates.length) { DRIVE[0] -= .2; if (DRIVE[0] < PL[0] + .3) DRIVE[0] = PL[0] + .3; }
const doorZ = frontAt(doorX) + WALL, inDeck = !NODECK && doorX > DECK[0] - .2 && doorX < DECK[2] + .2;
export const PORCH = inDeck && DECK[1] - doorZ < .5 ? null : [doorX - Math.max(1.4, door.w * .9 + .5), doorZ - .05, doorX + Math.max(1.4, door.w * .9 + .5), doorZ + 1.4];
if (PORCH && DRIVE && PORCH[0] < DRIVE[2] && PORCH[2] > DRIVE[0]) PORCH[0] = Math.max(PORCH[0], DRIVE[2] + .02);
export const GATEX = DRIVE && doorX < DRIVE[2] + .9 && doorX > DRIVE[0] - .9 ? DRIVE[2] + 1.7 : doorX;
/** дорожка вдоль террасы и плиты от калитки к двери; на снятом дворе – не длиннее, чем нужно */
export const CROSS = [DRIVE ? Math.min(DRIVE[2] - 2.4, DECK[0] - 1.8) : Math.max(PL[0] + .5, DECK[0] - 1.8), DECK[3] + .85, Math.min(PL[2] - 1.4, YARD ? Math.max(DECK[2], GATEX) + .8 : HB[2] + 11), DECK[3] + 2.15];
const slabTop = PORCH && !inDeck ? PORCH[3] + .3 : DECK[3] + .7;
export const SLABS = []; for (let z = slabTop + .3; z < S - .4; z += .86) SLABS.push([GATEX, z]);
export const STEPS = []; if (!YARD && PL[2] - HB[2] > 4) for (let i = 0, z = GB[1] - 1.5; z < DECK[3] - 1; i++, z += 2.1) STEPS.push([HB[2] + 1.9 + (i % 2) * .1, z]);
// ——— клумбы вдоль стен, где нет дверей
const free = (o, a, b, ax) => !holes.some(q => q.k !== 'window' && q.o[0] * o[0] + q.o[1] * o[1] > .9 && (ax ? q.x1 > a && q.x0 < b : q.z1 > a && q.z0 < b));
export const BEDS = [];
const bed = (x0, z0, x1, z1, n) => { if (x1 > x0 + .1 && z1 > z0 + .1 && x0 > PL[0] + .3 && x1 < PL[2] - .3 && z0 > PL[1] + .3 && z1 < S - .3) BEDS.push([x0, z0, x1, z1, n]); };
const cutBed = (o, a, b, make) => { const D = holes.filter(q => q.k !== 'window' && q.o[0] * o[0] + q.o[1] * o[1] > .9).map(q => o[0] ? [q.z0 - .7, q.z1 + .7] : [q.x0 - .7, q.x1 + .7]).sort((p, q) => p[0] - q[0]); let c = a; for (const [s, e] of D) { if (s > c + .8) make(c, Math.min(s, b)); c = Math.max(c, e); } if (b > c + .8) make(c, b); };
const wallW = GB[0] - WALL, wallE = GB[2] + WALL, wallN = GB[1] - WALL;
cutBed([-1, 0], GB[1] + .3, GB[3] - 1.6, (a, b) => bed(wallW - .5, a, wallW - .06, b, Math.round((b - a) * 3)));
cutBed([1, 0], GB[1] + .2, Math.min(GB[3], DECK[1]) - .3, (a, b) => bed(wallE + .3, a, wallE + .95, b, Math.round((b - a) * 3.3)));
cutBed([0, -1], GB[0] + 1, GB[2] - .1, (a, b) => bed(a, wallN - .8, b, wallN - .1, Math.round((b - a) * 2.9)));
if (GATEX > DECK[0] && GATEX < DECK[2]) { bed(DECK[0] + .3, DECK[3] + .32, GATEX - .9, DECK[3] + .72, Math.round((GATEX - DECK[0]) * 3)); bed(GATEX + .9, DECK[3] + .32, DECK[2] - .3, DECK[3] + .72, Math.round((DECK[2] - GATEX) * 3.2)); }
else bed(Math.max(DECK[0], GATEX + 1.3), DECK[3] + .32, DECK[2] - .3, DECK[3] + .72, Math.round((DECK[2] - DECK[0]) * 3.2));
bed(GATEX + 1.6, CROSS[3] + .45, GATEX + 2.3, S - .9, 18); if (!DRIVE || GATEX - DRIVE[2] > 1.2) bed(GATEX - 1.55, CROSS[3] - .4, GATEX - 1.15, S - .7, 14);
// ——— деревья: снятые настоящие или свои по краям участка, но не перед окнами и не на дорожках
export const EX = [[GB[0] - 1, GB[1] - 1.2, GB[2] + 1, GB[3] + .7], [DECK[0] - .2, DECK[1] - .4, DECK[2] + .2, DECK[3] + .4], [CROSS[0], CROSS[1], CROSS[2], CROSS[3]], ...(DRIVE ? [[DRIVE[0], DRIVE[1], DRIVE[2], DRIVE[3]]] : []), ...(PORCH ? [PORCH] : []), [GATEX - .8, slabTop, GATEX + .8, S]];
for (const r of V.levels.slice(1).flatMap(l => l.rooms)) { const b = box(r.poly); EX.push([b[0] - .7, b[1] - .7, b[2] + .7, b[3] + .7]); }
const clear = (x, z, r) => !EX.some(e => x > e[0] - r && x < e[2] + r && z > e[1] - r && z < e[3] + r);
export const PINES = [], BIRCHES = [];
if (YARD) YARD.trees.forEach((q, i) => (q.k === 'birch' ? BIRCHES.push([q.x, q.z, i % 2, q.h]) : PINES.push([q.x, q.z, i % 3, q.h])));
else {
  const put = (x, z, k, v, r = 1.4) => { if (x > PL[0] + 1 && x < PL[2] - 1 && z > PL[1] + 1 && z < S - 1.4 && clear(x, z, r)) (k ? BIRCHES : PINES).push([x, z, v]); };
  const W = PL[2] - PL[0], D = S - PL[1], n = Math.max(2, Math.round(W / 6.6)), m = Math.max(1, Math.round(D / 7.5)); let v = 0;
  for (let i = 0; i < n; i++) { put(PL[0] + 2.4 + (W - 4.8) * i / (n - 1), PL[1] + 1.7 + (i % 3) * .4, 0, v++ % 3, 1); if (i % 2) put(PL[0] + 2.4 + (W - 4.8) * (i + .55) / (n - 1), PL[1] + 1.9, 1, i % 2, 1); }
  for (let j = 1; j <= m; j++) { put(PL[0] + 2 + (j % 2) * .3, PL[1] + D * j / (m + .6), j % 2 ? 0 : 1, v++ % (j % 2 ? 3 : 2), .8); put(PL[2] - 2.4 + (j % 2) * .3, PL[1] + D * j / (m + .6), j % 3 === 2 ? 1 : 0, v++ % (j % 3 === 2 ? 2 : 3), .8); }
  put(HB[2] + 2.9, S - 3.3, 0, 2); if (HB[2] - HB[0] > 14) put(HB[2] - .9, S - 2.9, 1, 0); if (W > 38) put(HB[2] + 2.5, DECK[3] - 1.2, 1, 0, .4);
}
/** куда падает свет от садовых светильников */
export const LAMPS = []; SLABS.forEach((p, i) => { if (i % 2 === 0) LAMPS.push([p[0] + (i % 4 ? 1 : -1), p[1] + .2]); }); STEPS.forEach((p, i) => { if (i % 3 === 1) LAMPS.push([p[0] - .8, p[1]]); }); if (DRIVE) for (let z = DRIVE[1] + 7; z < S - 2; z += 4) LAMPS.push([DRIVE[0] - .8, z]);
/** масштаб камеры: маленький дом ближе, большой дальше */
export const K = Math.min(1.7, Math.max(.52, Math.max((HB[2] - HB[0]) / 22.7, (Math.max(HB[3], DECK[3]) - HB[1]) / 15.7)));
export const CX = (HB[0] + HB[2]) / 2, CZ = (HB[1] + HB[3]) / 2;
/** кусок стены под террасой: доска доходит до каждой стены */
export const DECKFILL = []; for (const r of G0) for (const f of r.faces) if (!f.s && f.o[1] > .9) { const x0 = Math.max(DECK[0], Math.min(f.a[0], f.b[0])), x1 = Math.min(DECK[2], Math.max(f.a[0], f.b[0])), z = f.a[1] + WALL - .1; if (x1 - x0 > .2 && z < DECK[1] - .05) DECKFILL.push([x0, z, x1, DECK[1] + .02]); }
/** карта участка для травы и укрытий: начало и размер, м */
export const MAP = [Math.floor(PL[0] - 7), Math.floor(PL[1] - 7), Math.ceil(PL[2] - PL[0] + 15), Math.ceil(S - PL[1] + 21)];
