// Живая студия: дом с участком, который крутят пальцем, нажимают и достраивают. Страница живёт внутри приложения
// (Views/LiveHouseView.swift) и говорит с ним через ask(): сохранить, посчитать трубы, собрать постройку, снять двор.
import * as T from 'three';
import { OrbitControls } from 'three/examples/jsm/controls/OrbitControls.js';
import { LIVE, V, YARD, fwd, inv, turn, t, num, rub, about, LOC } from './data.js';
import { FX, LOOKS, makePipe, makeMirror, makeMask, makeGrass, makeLife, makeLights, makeShelter, makeAir, makeSconces } from './fx.js';
import { setPBR, G, M, makeMaterials, load, Batch, wb, pineGeo, birchGeo, bushGeo, tuftGeo, inst, rnd, reseed, sky, SC } from './world.js';
import { buildHouse, LV, TOP, ROOF1 } from './house.js';
import { HB, PL, S as ST, RING, inPoly, DECK, NODECK, DECKFILL, DRIVE, PORCH, CROSS, SLABS, STEPS, BEDS, PINES, BIRCHES, LAMPS, GATEX, K, CX, CZ, EX } from './layout.js';
import { CAT, MATN, cost, make, makeParts } from './build.js';
import { understand, HINT } from './words.js';
import { buildNets, NETS, GRP } from './nets.js';

// ——— приложение
const host = window.webkit?.messageHandlers?.live;
/** спросить приложение; вне приложения (проверка в браузере) отвечает страница-заглушка */
const ask = (kind, data = {}) => host ? host.postMessage({ kind, ...data }) : Promise.resolve(window.LIVE_STUB ? window.LIVE_STUB(kind, data) : null);
const tick_ = () => ask('haptic');
const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const low = !!LIVE.low;
/** «Уменьшение движения»: сцена сама не крутится, камера и постройки встают на место сразу */
const calm = matchMedia('(prefers-reduced-motion: reduce)').matches;
if (LIVE.text) document.documentElement.style.fontSize = 16 * LIVE.text + 'px';

// ——— сцена
const cv = $('#c'), R = new T.WebGLRenderer({ canvas: cv, antialias: false, powerPreference: 'high-performance' });
let tier = LIVE.tier || 0;               // 0 – всё, 3 – слабый телефон: без мягких теней и размытия
let pr = low ? 1 : Math.min(devicePixelRatio || 1, tier >= 3 ? 1.25 : tier >= 2 ? 1.6 : 2);
R.setPixelRatio(pr); R.shadowMap.enabled = true; R.shadowMap.type = T.PCFSoftShadowMap; R.shadowMap.autoUpdate = false; R.toneMapping = T.ACESFilmicToneMapping;
cv.addEventListener('webglcontextlost', e => { e.preventDefault(); ask('lost'); });
const pipe = makePipe(R, { low }), mirror = makeMirror();
const S = new T.Scene(); S.fog = new T.Fog(0xc9d2d6, 70, 190);
const tall = () => innerWidth < innerHeight, F0 = () => tall() ? 46 : 34;
const cam = new T.PerspectiveCamera(F0(), 1, .1, 900);
const C = new OrbitControls(cam, cv); Object.assign(C, { enableDamping: true, dampingFactor: .07, minDistance: 3, maxDistance: 78 * Math.max(1, K), maxPolarAngle: 1.5, rotateSpeed: .62, zoomSpeed: .8, screenSpacePanning: false, autoRotate: !calm, autoRotateSpeed: .55 });
makeMaterials(); S.add(sky);
const PW = PL[2] - PL[0], PD = ST - PL[1], ext = Math.max(44, PW * .62 + 14), PCX = (PL[0] + PL[2]) / 2, PCZ = (PL[1] + ST) / 2;
const sun = new T.DirectionalLight(0xffffff, 3); sun.castShadow = true; sun.shadow.mapSize.setScalar(low ? 1024 : tier >= 2 ? 2048 : 3072); Object.assign(sun.shadow.camera, { left: -ext, right: ext, top: ext * .82, bottom: -ext * .82, near: 1, far: 180 }); sun.shadow.bias = -.0004; sun.shadow.normalBias = .07; sun.shadow.radius = 2.4; S.add(sun, sun.target); sun.target.position.set(PCX - 2, 0, PCZ);
const hemi = new T.HemisphereLight(0xbfd6ff, 0x55603a, .5); S.add(hemi);
const pm = new T.PMREMGenerator(R); let envT = null, time = LIVE.hour || 16.4, night = 0;
const col = (a, b, k) => new T.Color(a).lerp(new T.Color(b), k), ss = (a, b, x) => { x = Math.max(0, Math.min(1, (x - a) / (b - a))); return x * x * (3 - 2 * x); };
// время года: лето – основа, остальное ложится поверх
const SEA = { summer: ['Лето', 0, 0, 0, 0], autumn: ['Осень', 1, 0, 0, .22], winter: ['Зима', 0, 1, 0, .5], rain: ['Дождь', 0, 0, 1, .85] };
let sea = 'summer', seaGo = null, over = 0, envAt = -9;
const seaSet = (a, s, r, o) => { G.uAut.value = a; G.uSnow.value = s; G.uRain.value = r; over = o; };
const bulbs = []; let air = null, sconce = null, lights = {}, expo = 1.18, inK = 0; const hg = new T.Color();
const elev = h => Math.sin(Math.PI * (h - 4.6) / 16.8) * 56;
const grade = () => { const L = LOOKS.nat, lo = 1 - ss(4, 30, elev(time)), a = { ...L, wb: [L.wb[0] * (1 + .03 * lo * (1 - night)), L.wb[1], L.wb[2] * (1 - .05 * lo * (1 - night) + .03 * night)], vig: L.vig + .1 * night }; pipe.look(a, a, 0); };
function setTime(h, force) {
  time = h; const el = elev(h), az = (18 + 142 * (h - 4.6) / 16.8) * Math.PI / 180, e = el * Math.PI / 180, d = new T.Vector3(Math.cos(az) * Math.cos(e), Math.sin(e), Math.sin(az) * Math.cos(e));
  const day = ss(-3, 16, el), lo = 1 - ss(4, 30, el); night = 1 - ss(-5, 7, el); const U = sky.material.uniforms;
  U.uS.value.copy(d); U.uTop.value.copy(col(0x070d1c, 0x2f6fc0, day)).lerp(new T.Color(0x3a5f95), lo * day * .5); U.uHor.value.copy(col(0x18233a, 0xbfd4e4, day)).lerp(new T.Color(0xf0a871), lo * (1 - night) * .75); U.uSun.value.copy(col(0xffe9c8, 0xff8a3c, lo)).multiplyScalar(ss(-6, 2, el) * 1.1); U.uStar.value = night * (1 - over);
  U.uTop.value.lerp(new T.Color(0x7f8a97).multiplyScalar(.06 + .94 * day), over * .9); U.uHor.value.lerp(new T.Color(0xc4cad0).multiplyScalar(.07 + .93 * day), over * .85); U.uSun.value.multiplyScalar(1 - over * .85);
  const moon = night > .6; sun.position.copy(moon ? new T.Vector3(-.5, .8, .45) : d).normalize().multiplyScalar(80).add(sun.target.position); sun.color.copy(moon ? new T.Color(0x8fb0ff) : col(0xfff3e2, 0xff9a50, lo)); sun.intensity = (moon ? 2.2 : 3.6 * ss(-1, 9, el) + .02) * (1 - .78 * over);
  hemi.intensity = (.6 + .57 * day) * (1 + .55 * over * day); hemi.color.copy(col(0x4a63a0, 0xbcd3f5, day)); hg.copy(col(0x0c0f14, 0x5b6440, day)); S.fog.color.copy(U.uHor.value).multiplyScalar(.92);
  S.environmentIntensity = .6 + .5 * day; M.forest.color.copy(col(0x141c26, 0xc9d2b0, day)).lerp(new T.Color(0xe0a878), lo * (1 - night) * .35);
  const g = ss(.05, .8, night); M.lamp.emissiveIntensity = .25 + g * 8; M.strip.emissiveIntensity = g * 9; M.bulb.emissiveIntensity = .1 + g * 22; if (lights.pm) lights.pm.opacity = g * .62; if (sconce) sconce.m.color.set(0xff9c40).multiplyScalar(g * 1.15);
  G.uSD.value.copy(sun.position).sub(sun.target.position).normalize(); G.uSC.value.copy(sun.color).multiplyScalar(moon ? .12 : sun.intensity * .34); G.uWet.value = .62; grade(); bulbs.forEach(b => b.intensity = b.userData.p * g); G.uN.value = night; expo = 1.18 - .12 * night;
  if (force || Math.abs(h - envAt) > .3) { envAt = h; const s2 = new T.Scene(); s2.add(sky.clone()); const o = pm.fromScene(s2, 0, 1, 500); if (envT) envT.dispose(); envT = o; S.environment = o.texture; }
  R.shadowMap.needsUpdate = true;
}

// ——— дом
const H = buildHouse(); S.add(H.root); const pick = [...H.pick], NL = LV.length;
const bands = []; H.root.traverse(x => { if (x.isMesh && x.userData.k !== 'wall' && (x.material === M.plaster)) { x.userData.fm = 'plaster'; x.userData.uvS = SC.plaster; bands.push(x); } });
for (const r of [...H.rooms].sort((a, b) => b.a - a.a).slice(0, 6)) { const b = new T.PointLight(0xffc98a, 0, 7 + Math.sqrt(r.a), 1.7); b.position.set(r.x, LV[r.l] + 2.4, r.z); b.userData.p = Math.min(26, 8 + r.a * .4); S.add(b); bulbs.push(b); }
{ const wl = new T.PointLight(0xffb870, 0, 14, 1.8); wl.position.set((DECK[0] + DECK[2]) / 2 - 1, 2.7, DECK[3] - 2.2); wl.userData.p = 16; S.add(wl); bulbs.push(wl); }

// ——— участок
const yard = new T.Group(), forests = []; S.add(yard);
const ground = new T.Mesh(new T.PlaneGeometry(420, 420), M.ground); ground.rotation.x = -Math.PI / 2; ground.receiveShadow = true; ground.userData = { k: 'lawn' }; S.add(ground); pick.push(ground);
{
  const B = new Batch(), rect = (k, q, h, y) => wb(B, k, q[2] - q[0], h, q[3] - q[1], (q[0] + q[2]) / 2, y, (q[1] + q[3]) / 2);
  const D = DECK, dw = D[2] - D[0], dz = (D[1] + D[3]) / 2, dcx = (D[0] + D[2]) / 2;
  if (!NODECK) { rect('deck', D, .16, .1); for (const q of DECKFILL) rect('deck', q, .16, .1); wb(B, 'concrete', dw, .06, .35, dcx, .03, D[3] + .17); } if (PORCH) rect('concrete', PORCH, .1, .05);
  if (DRIVE) rect('paver', DRIVE, .06, .03); rect('paver', CROSS, .05, .025);
  for (const p of SLABS) B.rbox('concrete', 1.25, .08, .62, p[0], .045, p[1], 0, .02); for (const p of STEPS) B.rbox('concrete', .62, .08, 1.1, p[0], .045, p[1], 0, .02);
  // мебель на террасе: столько, сколько помещается
  const sofa = (x, z, w, a) => { const q = new Batch(); q.rbox('wood', w, .14, .85, 0, .2, 0, 0, .03).rbox('grey', w - .06, .2, .8, 0, .38, 0, 0, .07).rbox('grey', w, .42, .18, 0, .62, -.34, 0, .07); for (const s of [-1, 1]) q.rbox('wood', .09, .36, .85, s * w / 2, .4, 0, 0, .03); q.rbox('terra', .4, .36, .13, -w * .28, .64, -.16, 0, .06).rbox('white', .38, .34, .13, w * .25, .63, -.16, 0, .06); for (const m in q.m) for (const g of q.m[m]) { g.rotateY(a); g.translate(x, .18, z); (B.m[m] ??= []).push(g); } };
  const lounge = x => { sofa(x, dz + 1.25, 2.5, Math.PI); if (dw > 7) { sofa(x - 2.2, dz - .05, 1.7, Math.PI / 2); sofa(x + 2.2, dz - .15, 1, -Math.PI / 2); } B.rbox('wood', 1.3, .3, .75, x, .36, dz - .15, 0, .03).cyl('fire', .12, .02, .3, x, .66, dz - .15, 10).cyl('stone', .2, .2, .08, x, .54, dz - .15, 18); };
  const dining = x => { const z = dz + .05; B.rbox('wood', 2.4, .06, 1, x, .92, z, 0, .02); for (const s of [-1, 1]) for (const e of [-1, 1]) wb(B, 'frame', .06, .74, .06, x + s * 1.05, .55, z + e * .38); for (let i = 0; i < 3; i++) for (const s of [-1, 1]) { B.rbox('fabric', .48, .06, .46, x - .8 + i * .8, .62, z + s * .78, 0, .03).rbox('fabric', .46, .4, .05, x - .8 + i * .8, .88, z + s, 0, .02); for (const e of [-1, 1]) B.cyl('frame', .012, .012, .42, x - .8 + i * .8 + e * .2, .4, z + s * .78, 6); } };
  if (NODECK) { } else if (dw > 11) { lounge(D[2] - 4.3); dining(D[0] + Math.max(3, dw * .38)); } else if (dw > 5.6) lounge(dcx + .4); else dining(dcx);
  if (!NODECK) for (const [x, z] of [[D[0] + .5, D[3] - 1.1], [D[2] - .6, D[1] + .9], [D[2] - .6, D[3] - .7]]) { B.cyl('concrete', .28, .36, .62, x, .48, z, 20); B.add('leaf', bushGeo(1.1, 1.3, 16), x, .75, z); }
  // забор по границе; ворота и калитка – там, где въезд и дорожка пересекают её со стороны улицы
  const fe = (p, q, h) => { const dx = q[0] - p[0], dz = q[1] - p[1], L = Math.hypot(dx, dz); if (L < .4) return; const n = Math.max(1, Math.round(L / 2.6)), a = -Math.atan2(dz, dx); for (let i = 0; i <= n; i++) wb(B, 'frame', .08, h, .08, p[0] + dx * i / n, h / 2, p[1] + dz * i / n, a); for (let y = .12; y < h; y += .15) B.add('cap', new T.BoxGeometry(L, .115, .03), p[0] + dx / 2, y + .05, p[1] + dz / 2, a); };
  const sides = RING.map((p, i) => ({ p, q: RING[(i + 1) % RING.length], gaps: [] }));
  for (const [a, b] of [...(DRIVE ? [[DRIVE[0] - .1, DRIVE[2] + .1]] : []), [GATEX - 1.05, GATEX + 1.05]]) {
    let near = null, z = -1e9; for (const s of sides) { const k = ((a + b) / 2 - s.p[0]) / (s.q[0] - s.p[0]), y = s.p[1] + (s.q[1] - s.p[1]) * k; if (k >= 0 && k <= 1 && y > z) { near = s; z = y; } }
    near?.gaps.push([a, b].map(x => Math.min(1, Math.max(0, (x - near.p[0]) / (near.q[0] - near.p[0])))).sort((x, y) => x - y));
  }
  for (const { p, q, gaps } of sides) {
    const h = YARD?.fence || (gaps.length ? 1.4 : 1.75), at = k => [p[0] + (q[0] - p[0]) * k, p[1] + (q[1] - p[1]) * k]; let c = 0;
    for (const [a, b] of gaps.sort((x, y) => x[0] - y[0])) { if (a > c) fe(at(c), at(a), h); c = Math.max(c, b); for (const k of [a, b]) { const [x, z] = at(k); wb(B, 'stone', .5, 1.9, .5, x, .95, z); wb(B, 'cap', .6, .07, .6, x, 1.93, z); } }
    fe(at(c), q, h);
  }
  // улица
  wb(B, 'asphalt', 170, .04, 6.4, CX, .02, ST + 6.3); for (const s of [-1, 1]) wb(B, 'concrete', 170, .12, .22, CX, .05, ST + 6.3 + s * 3.3); for (let x = -72; x < 78; x += 5) wb(B, 'white', 2.2, .012, .12, CX + x, .046, ST + 6.3); wb(B, 'paver', 170, .07, 1.8, CX, .035, ST + 2);
  for (const x of [CX - 25.4, CX + 2.7, CX + 28.6]) B.cyl('frame', .09, .06, 6, x, 3, ST + 3, 10).rbox('frame', .18, .08, 1.5, x, 6, ST + 3.6, 0, .03).rbox('lamp', .14, .03, .6, x, 5.95, ST + 4.1, 0, .01);
  for (const [x, z] of LAMPS) B.cyl('frame', .05, .05, .5, x, .25, z, 10).cyl('lamp', .07, .07, .1, x, .52, z, 12);
  yard.add(B.build());
  reseed(41); const fl = []; for (const [x0, z0, x1, z1, n] of BEDS) for (let i = 0; i < n; i++) fl.push([x0 + (x1 - x0) * rnd(), z0 + (z1 - z0) * rnd(), .75 + rnd() * .5]); if (fl.length) yard.add(inst(tuftGeo(.85, .85, 3), M.flower, fl));
  const hb = []; if (!YARD) for (let x = Math.max(GATEX + 1.9, (DRIVE ? DRIVE[2] : 0) + 1.2); x < PL[2] - .6; x += .62) hb.push([x, ST - .65, 1]); if (!YARD) for (let z = PL[1] + 1; z < ST - .9; z += .62) hb.push([PL[2] - .65, z, 1]); if (hb.length) yard.add(inst(bushGeo(1, 1.35, 22), M.leaf, hb));
  // лесная трава за забором
  reseed(99); const F = []; while (F.length < 900) { const x = PCX - 53 + rnd() * 106, z = PL[1] - 27 + rnd() * 84; if (x > PL[0] - 1 && x < PL[2] + 1 && z > PL[1] - .4 || z > ST) continue; const k = .45 + rnd() * .35; F.push([x, z, 1.6 + rnd() * 1.8, -.02, undefined, 1, [k, k * .9, k * .6]]); } yard.add(inst(tuftGeo(.4, .22, 2), M.tuft, F, false));
}
// деревья: свои у дома и лес вокруг
const trees = [], veil = []; let across; const light = tier >= 2;
{
  reseed(17); const vs = [0, 1, 2].map(i => pineGeo([15, 17, 13.5][i], light ? 80 : 125)), bs = [0, 1].map(i => birchGeo([9, 7.6][i], light ? 60 : 92)), far = []; let g = 0;
  while (far.length < (light ? 46 : 78) && g++ < 4000) { const x = PCX - 60 + rnd() * 120, z = PL[1] - 37 + rnd() * (PD + 37); if (x > PL[0] - 2.2 && x < PL[2] + 2.2 && z > PL[1] - 2.2 || z > ST) continue; if (far.some(p => Math.hypot(p[0] - x, p[1] - z) < 3.6)) continue; far.push([x, z, rnd() * 3 | 0]); }
  const all = [...PINES, ...far]; for (let v = 0; v < 3; v++) { const L = all.filter(p => p[2] === v).map(p => [p[0], p[1], p[3] ? p[3] / [15, 17, 13.5][v] : .86 + rnd() * .32]); if (!L.length) continue; const a = inst(vs[v][0], M.bark, L), b = inst(vs[v][1], M.pine, L); yard.add(a, b); veil.push([a, L], [b, L]); }
  for (const v of [0, 1]) { const L = BIRCHES.filter(p => p[2] === v).map(p => [p[0], p[1], p[3] ? p[3] / [9, 7.6][v] : .9 + rnd() * .25]); if (!L.length) continue; const a = inst(bs[v][0], M.birchBark, L), b = inst(bs[v][1], M.leaf, L); yard.add(a, b); veil.push([a, L], [b, L]); }
  { const L = []; for (let i = 0; i < 26; i++) L.push([CX - 43 + i * 3.4 + rnd() * 2, ST + 13 + rnd() * 7, .9 + rnd() * .4]); across = new T.Group(); across.add(inst(vs[0][0], M.bark, L, false), inst(vs[0][1], M.pine, L, false)); across.visible = false; S.add(across); }
  trees.push(...PINES.map(p => [p[0], p[1], 'Сосна', Math.round(p[3] || 15)]), ...BIRCHES.map(p => [p[0], p[1], 'Берёза', Math.round(p[3] || 8)]));
  for (const q of trees) { const m = new T.Mesh(new T.CylinderGeometry(.9, .6, q[3], 6), new T.MeshBasicMaterial({ visible: false })); m.position.set(q[0], q[3] / 2, q[1]); m.userData = { k: 'tree', n: q[2], h: q[3], x: q[0], z: q[1] }; S.add(m); pick.push(m); }
  for (const [r, h, o] of [[74, 22, 0], [92, 28, .37]]) { const k = Math.max(1, PW / 53), g = new T.CylinderGeometry(r * k, r * k, h, 64, 1, true), u = g.attributes.uv; for (let i = 0; i < u.count; i++) u.setX(i, u.getX(i) * (r > 80 ? 5 : 4) + o); const m = new T.Mesh(g, M.forest.clone()); m.material.onBeforeCompile = M.forest.onBeforeCompile; m.material.side = T.BackSide; m.position.set(CX, h / 2 - 1.2, CZ); m.renderOrder = r > 80 ? -2 : -1; S.add(m); forests.push(m); }
}
const mask = makeMask(RING), field = makeGrass(mask, low ? 170 : tier >= 3 ? 150 : tier >= 1 ? 210 : 250), life = makeLife(mask, trees, S); yard.add(field, life);
lights = makeLights(yard, [...LAMPS.map(p => [p[0], p[1], 3]), [CX + 2.7, ST + 4.1, 11], [CX - 25.4, ST + 4.1, 11], [CX + 28.6, ST + 4.1, 11], ...(NODECK ? [] : [[DECK[0] + (DECK[2] - DECK[0]) * .32, (DECK[1] + DECK[3]) / 2, 5, .2], [DECK[0] + (DECK[2] - DECK[0]) * .72, (DECK[1] + DECK[3]) / 2, 5, .2]])]); yard.add(lights);
const shel = makeShelter(LV); G.uShel.value = shel.t; air = makeAir(low); S.add(air); sconce = makeSconces(H.bra); if (H.g[0]) H.g[0].add(sconce);

// двор отражается в стёклах
const cubeRT = new T.WebGLCubeRenderTarget(low ? 96 : light ? 160 : 224, { type: T.HalfFloatType }), cube = new T.CubeCamera(.3, 420, cubeRT); cube.position.set(CX + 3, 2.4, DECK[3] + 3); let probeT = null, probeAt = -9;
function probe() { if (xray) return; probeAt = time; const h = [H.root, hl, field, N.root].filter(o => o.visible); h.forEach(o => o.visible = false); const k = G.uRS.value; G.uRS.value = 0; across.visible = true; R.setRenderTarget(null); cube.update(R, S); across.visible = false; h.forEach(o => o.visible = true); G.uRS.value = k; const o = pm.fromCubemap(cubeRT.texture); if (probeT) probeT.dispose(); probeT = o; M.glass.envMap = o.texture; M.glass.needsUpdate = true; }
const floors = () => H.rooms.map(q => [q.f.material, q.f.userData.mat === 'concrete' ? 'floorC' : q.f.userData.mat]);
const season = k => { if (sea === k) return; seaGo = { a: [G.uAut.value, G.uSnow.value, G.uRain.value, over], b: SEA[k].slice(1), s: performance.now() }; sea = k; save(); };
let rs = tier >= 1 ? 2 : 1, ldt = .016, fr = 0;
function draw() {
  const live = !xray && G.uR.value > 199, u = pipe.fin.uniforms; if (!xray) field.aim(cam, innerHeight * pr);
  inK += ((inside ? 1 : 0) - inK) * .08; G.uIns.value = inK; R.toneMappingExposure = expo * (1 + inK * (.62 - .45 * night)); hemi.groundColor.copy(hg).lerp(new T.Color(0xd9c9b4), inK * (1 - night * .7));
  G.uRS.value = live ? 1 : 0; if (live && (fr % rs === 0 || !G.uRT.value)) { if (!mirror.render(R, S, cam, inside ? LV[inside.l] + .02 : .1, [field, life, hl, air])) G.uRS.value = 0; }
  u.uB.value = xray ? .12 : .03 + .19 * night; u.uG.value = xray ? 0 : 1; u.uAO.value = live ? 1 : 0; u.uVo.value = live && (cut >= NL || inside) && tier < 4 ? 1 : 0; u.uDf.value = live && tier < 3 && cam.position.distanceTo(C.target) < 17 ? 1 : 0; u.uEy.value = live ? 1 : 0;
  const lo = 1 - ss(6, 46, elev(time)), m = pipe.mV.uniforms; m.uDn.value = (.001 + .0062 * lo * (1 - night) * (1 - .55 * Math.min(1, Math.max(0, (cam.position.y - 4) / 14))) + .0022 * night + .006 * G.uRain.value + .003 * G.uSnow.value) * (inside ? .5 : 1); m.uVC.value.copy(sun.color).multiplyScalar(sun.intensity * (night > .6 ? .5 : 2.9)); m.uAC.value.copy(S.fog.color).multiplyScalar(.26);
  pipe.mD.uniforms.uF.value = .5 + (card.classList.contains('on') && tall() ? card.offsetHeight / innerHeight * .5 : 0); pipe.mD.uniforms.uA.value = 1.55;
  pipe.render(S, cam, xray ? .45 : 2.6 - 1.6 * night, sun, ldt);
}
// дерево между камерой и домом уходит с дороги
let va = 0; function clearView(n) { if (n - va < 120) return; va = n; const cx = cam.position.x, cz = cam.position.z, tx = C.target.x, tz = C.target.z, dx = cx - tx, dz = cz - tz, L = Math.hypot(dx, dz) || 1, wide = Math.min(9, 2.5 + L * .16); let ch = false; for (const v of veil) { const [o, l] = v; v.m ??= o.instanceMatrix.array.slice(); v.h ??= []; l.forEach((p, i) => { const px = p[0] - tx, pz = p[1] - tz, a = (px * dx + pz * dz) / L, b = Math.abs(px * dz - pz * dx) / L, hide = !inside && a > 7 && a < L + 4 && b < wide * (.35 + .65 * a / L) && cam.position.y < 60; if (hide !== !!v.h[i]) { v.h[i] = hide; for (let k = 0; k < 16; k++) o.instanceMatrix.array[i * 16 + k] = hide ? 0 : v.m[i * 16 + k]; o.instanceMatrix.needsUpdate = true; ch = true; } }); } if (ch) R.shadowMap.needsUpdate = true; }

// ——— жизнь: дым из трубы и птицы
const smoke = new T.Points(new T.BufferGeometry().setAttribute('position', new T.BufferAttribute(new Float32Array(48 * 3), 3)), new T.PointsMaterial({ size: 1.5, transparent: true, opacity: .1, color: 0xdfe3e8, depthWrite: false, map: (() => { const c = document.createElement('canvas'); c.width = c.height = 64; const x = c.getContext('2d'), g = x.createRadialGradient(32, 32, 0, 32, 32, 32); g.addColorStop(0, 'rgba(255,255,255,1)'); g.addColorStop(1, 'rgba(255,255,255,0)'); x.fillStyle = g; x.fillRect(0, 0, 64, 64); return new T.CanvasTexture(c); })() })); smoke.frustumCulled = false; smoke.visible = !!H.chimney; if (H.roof[TOP]) H.roof[TOP].add(smoke);
const smo = [...Array(48)].map((_, i) => ({ t: i / 48 }));
const birds = [...Array(7)].map((_, i) => { const g = new T.BufferGeometry(); g.setAttribute('position', new T.BufferAttribute(new Float32Array([0, 0, 0, -.5, .1, .12, -.1, 0, -.16, 0, 0, 0, .5, .1, .12, .1, 0, -.16]), 3)); const m = new T.Mesh(g, new T.MeshBasicMaterial({ color: 0x15181c, side: T.DoubleSide })); m.userData.o = i * .8; S.add(m); return m; });

// ——— подсветка выбранного
const hl = new T.Group(); S.add(hl); const hm = new T.MeshBasicMaterial({ color: 0xffc400, transparent: true, opacity: .22, depthWrite: false, polygonOffset: true, polygonOffsetFactor: -2, polygonOffsetUnits: -2 }), el = new T.LineBasicMaterial({ color: 0xffd23a });
let sel = null, marked = null; const mark = o => { hl.children.forEach(c => c.isLineSegments && c.geometry.dispose()); hl.clear(); hl.position.set(0, 0, 0); marked = o?.position ? { o, at: o.position.clone() } : null; if (!o) return; const add = m => { if (!m.geometry || m.isInstancedMesh) return; m.updateWorldMatrix(true, false); const a = new T.Mesh(m.geometry, hm); a.matrixAutoUpdate = false; a.matrix.copy(m.matrixWorld); hl.add(a); if (m.geometry.attributes.position.count < 9000) { const e = new T.LineSegments(new T.EdgesGeometry(m.geometry, 30), el); e.matrixAutoUpdate = false; e.matrix.copy(m.matrixWorld); hl.add(e); } }; o.isMesh ? add(o) : o.children.forEach(add); };

// ——— камера
let fly = null; const ease = u => u < .5 ? 4 * u * u * u : 1 - (-2 * u + 2) ** 3 / 2;
const to = (p, q, ms = 1300, f = F0()) => { C.autoRotate = false; if (calm) ms = 1; fly = { p0: cam.position.clone(), t0: C.target.clone(), p1: new T.Vector3(...p), t1: new T.Vector3(...q), f0: cam.fov, f1: f, s: performance.now(), ms }; };
const around = (x, z, r = 12, y = 1.2) => { const d = cam.position.clone().sub(C.target).setY(0).normalize(); to([x + d.x * r, y + r * .55, z + d.z * r], [x, y, z]); };
const HY = ROOF1 / 6.76; // выше дом – выше точка, куда смотрим
let inside = null; const HOME = () => tall() ? [[CX + 19.6 * K, 1.2 * HY + 21.8 * K, CZ + 50.5 * K], [CX, 1.2 * HY, CZ + 4.1 * K]] : [[CX + 21.6 * K, 1.8 * HY + 13.2 * K, CZ + 37.5 * K], [CX + .6, 1.8 * HY, CZ + 3.5 * K]];
const enter = r => {
  inside = r; const w = r.open.filter(o => o.k === 'window').map(o => [(o.a[0] + o.b[0]) / 2, (o.a[1] + o.b[1]) / 2]);
  const p = w.length ? w.reduce((a, c) => Math.hypot(c[0] - r.x, c[1] - r.z) > Math.hypot(a[0] - r.x, a[1] - r.z) ? c : a) : [r.x, r.z]; let s = r.poly.reduce((a, c) => Math.hypot(c[0] - p[0], c[1] - p[1]) > Math.hypot(a[0] - p[0], a[1] - p[1]) ? c : a); s = [s[0] + (r.x - s[0]) * .24, s[1] + (r.z - s[1]) * .24];
  const y = LV[r.l] + 1.65, dx = p[0] - s[0], dz = p[1] - s[1], L = Math.hypot(dx, dz) || 1; C.minDistance = .3; C.maxPolarAngle = 2.4; to([s[0], y, s[1]], [s[0] + dx / L * 1.6, y - .12, s[1] + dz / L * 1.6], 1900, 62);
  show({ t: t(r.n), s: t('%@ м², %@ этаж', num(r.a), r.l + 1), b: [[t('Поменять пол'), () => floorCard(r)], [t('Мебель и стены'), () => quit('edit', { room: r.id })]] });
};
const leave = () => { inside = null; C.minDistance = 3; C.maxPolarAngle = 1.5; hide(); to(...HOME()); };

// ——— целиком, по этажам, рентген
let cut = NL, xray = false; const lift = V.levels.map(() => [0, 0]);
$('#vw').innerHTML = `<button data-v="${NL}" class="on">${esc(t('Дом'))}</button>` + (NL > 1 ? V.levels.map((_, i) => NL - 1 - i).map(i => `<button data-v="${i}">${esc(t('%@ этаж', i + 1).replace(/^./, c => c.toUpperCase()))}</button>`).join('') : `<button data-v="0">${esc(t('Без крыши'))}</button>`) + (LIVE.only ? '' : `<button data-v="p">${esc(t('План'))}</button>`);
if (LIVE.only) $('.sd').hidden = true;   // «Рентген» с экрана сетей: только он, двор и стройка — в студии
const mode = () => $$('#vw button').forEach(b => b.classList.toggle('on', +b.dataset.v === cut));
const view = n => { cut = n; mode(); if (xray) { N.lv(n); to(...XV()); xCard(); return; } if (inside) leave(); const y = n >= NL ? 0 : LV[n]; to(...(n >= NL ? HOME() : tall() ? [[CX + 9.8 * K, y + 31 * K, CZ + 27.5 * K], [CX, y, CZ + 1.5 * K]] : [[CX + 8.7 * K, y + 24 * K, CZ + 21.5 * K], [CX, y, CZ + 1.5 * K]]), 1400); mark(null); hide(); };
const XM = new T.ShaderMaterial({ transparent: true, depthWrite: false, blending: T.AdditiveBlending, side: T.DoubleSide, vertexShader: 'varying vec3 n_,v_;void main(){vec4 m=modelViewMatrix*vec4(position,1.);n_=normalize(normalMatrix*normal);v_=normalize(-m.xyz);gl_Position=projectionMatrix*m;}', fragmentShader: 'varying vec3 n_,v_;void main(){float r=pow(1.-abs(dot(normalize(n_),normalize(v_))),2.6);gl_FragColor=vec4(vec3(.34,.46,.66)*(.003+.062*r),1.);}' }), XK = ['plaster', 'inner', 'slats', 'stone', 'brick', 'dark', 'gravel', 'concrete', 'green', 'cap'];
let N = { root: new T.Group(), pick: [], only() { }, focus() { }, lv() { }, ok() { return true; }, sum() { return { m: 0, p: 0, d: 0 }; } }, netsReady = false;
const grid = new T.GridHelper(80, 80, 0x2b3444, 0x1a2029); grid.position.set(CX, -.02, CZ); grid.visible = false; S.add(grid);
const wait = k => { $('#wk').hidden = !k; $('#wk span').textContent = k || ''; };
let xb = false;
async function setX(v) {
  if (!v && LIVE.only) return quit('close');
  if (xb || v === xray) return;
  if (v && !netsReady) { xb = $('#xr').disabled = true; wait(t('Считаю трубы и провода')); let e = null; try { e = await ask('eng'); } catch (_) { } wait(''); xb = $('#xr').disabled = false; if (!e || !(e.runs || []).length) return say(t('Для рентгена нужны трубы и провода. Сначала посчитайте электрику и воду.'), LIVE.only || LIVE.demo ? null : [t('Посчитать'), () => quit('engineering')]); N = buildNets(e); S.add(N.root); netsReady = true; }
  xray = v; document.body.classList.toggle('xr', v); $('#xr').classList.toggle('on', v); N.root.visible = v; N.only(null); N.focus(null); N.lv(NL); xg = -1; if (inside) { inside = null; C.minDistance = 3; C.maxPolarAngle = 1.5; }
  H.root.traverse(o => { if (!o.isMesh) return; if (v) { o.userData.m0 = o.material; o.userData.v0 = o.visible; const k = o.userData.mat; if (o.userData.k === 'room' || XK.includes(k) || o.userData.k === 'wall') o.material = XM; else o.visible = false; } else if (o.userData.m0) { o.material = o.userData.m0; o.visible = o.userData.v0; o.userData.m0 = null; } });
  yard.visible = !v; ground.visible = !v; forests.forEach(f => f.visible = !v); air.visible = !v; smoke.visible = !v && !!H.chimney; grid.visible = v; sky.visible = !v; S.background = v ? new T.Color(0x05070d) : null; S.fog.near = v ? 200 : 70; S.fog.far = v ? 400 : 190; built.forEach(o => o.visible = !v); cut = NL; mode(); mark(null);
  if (v) { to(...XV()); xCard(); } else { hide(); to(...HOME()); } R.shadowMap.needsUpdate = true;
}
const XV = () => { const y = (cut < NL ? LV[cut] : 0); return tall() ? [[CX + 27.6 * K, y + 26 * K, CZ + 46.5 * K], [CX + 1.8 * K, y + 4.2, CZ]] : [[CX + 21.6 * K, y + 17 * K, CZ + 34.5 * K], [CX + 2.2 * K, y + 1.2, CZ + 1.9]]; };
let xg = -1; const has = g => g[1].some(k => NETS.some(n => n.k === k)), hue = k => (NETS.find(n => n.k === k) || { c: '#888' }).c;
const xCard = () => { N.focus(null); N.only(xg < 0 ? null : GRP[xg][1]); const g = GRP[xg], q = g ? N.sum(g[1]) : null; show({ t: q ? `${t(g[0])}: ${about(q.p)}` : t('Рентген дома'), s: q ? t(g[2] === 'кабеля' ? '%@ м кабеля, точек: %@. Нажмите на линию' : '%@ м труб, точек: %@. Нажмите на линию', num(q.m, 0), q.d) : t('Выберите, что показать'), h: `<div class="xg">${GRP.map((g, i) => has(g) ? `<button data-g="${i}" class="${i === xg ? 'on' : ''}"><i style="background:${g[1].length > 1 ? `linear-gradient(90deg,${g[1].map(k => hue(k) + ' 50%').join(',')})` : hue(g[1][0])}"></i>${esc(t(g[0]))}</button>` : '').join('')}</div>`, b: xg === 3 && N.panel?.at ? [[t('Открыть щиток'), () => netPick(N.panel)]] : [], on: e => $$('.xg button', e).forEach(b => b.onclick = () => { const i = +b.dataset.g; xg = xg === i ? -1 : i; tick_(); xCard(); }) }); $('.x', card).onclick = () => setX(false); };
function netPick(q) { N.focus(q); const bx = N.box(q.id) || [q.at, 6], p = bx[0], r = Math.max(7, bx[1] * (tall() ? 2.7 : 1.9)); to([p[0] + r * .35, p[1] + r * .55, p[2] + r * .78], p, 1200); show({ t: q.t, s: q.s, h: (q.h || '') + `<p class="nt">${esc(t('Это расчёт. Перед сверлением проверьте детектором.'))}</p>`, b: [[t('Назад'), () => { xCard(); to(...XV()); }]], on: e => $$('.pn button', e).forEach(b => b.onclick = () => { $$('.pn button', e).forEach(x => x.classList.toggle('on', x === b)); N.line(+b.dataset.c); tick_(); }) }); const g = GRP.findIndex(x => x[1].includes(q.net)); if (g >= 0) { xg = g; N.only(GRP[g][1]); } }

// ——— нижняя карточка
const card = $('#cd'); let acts = [];
function show(o) { acts = o.b || []; card.innerHTML = `<button class="x" aria-label="${esc(t('Закрыть'))}"><svg viewBox="0 0 20 20"><path d="M5 5l10 10M15 5L5 15"/></svg></button><h2></h2><p></p>${o.h || ''}<div class="bt">${acts.map((a, i) => `<button data-i="${i}" class="${i ? 'se' : ''}"></button>`).join('')}</div>`; $('h2', card).textContent = o.t; $('p', card).textContent = o.s || ''; $$('.bt button', card).forEach((b, i) => { b.textContent = acts[i][0]; b.onclick = () => { tick_(); acts[i][1](); }; }); document.documentElement.style.setProperty('--ch', card.offsetHeight + 'px'); $('.x', card).onclick = () => { if (inside) leave(); else { hide(); mark(null); sel = null; } }; card.classList.add('on'); document.body.classList.add('has'); o.on && o.on(card); }
const hide = () => { card.classList.remove('on'); document.body.classList.remove('has'); };
const toast = $('#ts'); let tt; const say = (s, act) => { toast.innerHTML = `<span>${esc(s)}</span>${act ? `<button>${esc(act[0])}</button>` : ''}`; if (act) $('button', toast).onclick = () => { toast.classList.remove('on'); act[1](); }; toast.classList.add('on'); clearTimeout(tt); tt = setTimeout(() => toast.classList.remove('on'), act ? 9000 : 3800); };

// ——— фасад и полы
const FP = LIVE.prices?.facade || {}, LP = LIVE.prices?.floor || {};
const FACA = [['plaster', 'Штукатурка', 1650, '#f3efe8'], ['slats', 'Лиственница', 4900, 'linear-gradient(90deg,#b77f45 45%,#7b4f26 46% 54%,#c08a50 55%)'], ['stone', 'Камень', 4300, 'linear-gradient(#c9b798 40%,#8f7f66 42% 48%,#d6c7a8 50%)'], ['brick', 'Кирпич', 3700, 'linear-gradient(#8f4530 44%,#cbbdae 45% 52%,#a4553c 53%)'], ['dark', 'Чёрное дерево', 5600, 'linear-gradient(90deg,#33302d 45%,#111 46% 54%,#3f3a36 55%)']].map(a => [a[0], a[1], FP[a[0]] || a[2], a[3]]);
const FLO = [['oak', 'Дуб', 4300, '#b48a5a'], ['walnut', 'Орех', 6900, '#5b3820'], ['marble', 'Мрамор', 7800, '#e9e7e3'], ['tile', 'Плитка', 2400, '#bdbab3'], ['concrete', 'Микроцемент', 3600, '#9b9892']].map(a => [a[0], a[1], LP[a[0]] || a[2], a[3]]);
const sw = (l, on) => `<div class="sw">${l.map((m, i) => `<button data-m="${i}" class="${m[0] === on ? 'on' : ''}"><i style="background:${m[3]}"></i><span>${esc(t(m[1]))}</span></button>`).join('')}</div>`;
const rescale = (x, m) => { const a = x.geometry = x.geometry.clone(), uv = a.attributes.uv, k = (x.userData.uvS || 1) / (SC[m] || 1); for (let i = 0; i < uv.count; i++) uv.setXY(i, uv.getX(i) * k, uv.getY(i) * k); x.userData.uvS = SC[m] || 1; x.material = M[m]; };
const walls = () => H.pick.filter(x => x.userData.k === 'wall'), facade = m => FACA.find(q => q[0] === m) || FACA[0];
const paint = (set, m, all) => { if (all) bands.filter(x => x.userData.fm !== m).forEach(x => { rescale(x, m); x.userData.fm = m; }); set.forEach(x => { if (x.userData.mat === m) return; rescale(x, m); x.userData.mat = m; }); };
if (LIVE.state?.facade && LIVE.state.facade !== 'plaster') bands.forEach(x => { rescale(x, LIVE.state.facade); x.userData.fm = LIVE.state.facade; });
let undo = null; const facBack = (s, b) => { s.forEach(([x, m]) => { if (x.userData.mat !== m) { rescale(x, m); x.userData.mat = m; } }); b.forEach(([x, m]) => { if (x.userData.fm !== m) { rescale(x, m); x.userData.fm = m; } }); };
/** одеть стену или весь дом; «Вернуть» возвращает как было */
function dress(o, m, all) { const s = walls().map(x => [x, x.userData.mat]), k = bands.map(x => [x, x.userData.fm]); undo = () => facBack(s, k); paint(all ? walls() : [o], m, all); pulse(); save(); wallCard(o, all); }
function wallCard(o, all) {
  const u = o.userData, set = all ? walls() : [o], ar = set.reduce((s, x) => s + x.userData.area, 0), sum = set.reduce((s, x) => s + x.userData.area * facade(x.userData.mat)[2], 0), one = set.every(x => x.userData.mat === u.mat), name = t(facade(u.mat)[1]).toLowerCase(); mark(all ? { children: set } : o);
  if (!all && cam.position.distanceTo(C.target) > 16) { o.geometry.computeBoundingBox(); const b = o.geometry.boundingBox.clone().applyMatrix4(o.matrixWorld).getCenter(new T.Vector3()), r = tall() ? 17 : 13; to([b.x + u.o[0] * r + u.o[1] * r * .3, b.y + r * .28, b.z + u.o[1] * r + u.o[0] * r * .3], [b.x, b.y, b.z]); }
  show({ t: about(sum), s: !all ? t('Стена: %@, %@ м², %@', t(u.room), num(ar), name) : one ? t('Весь фасад, %@ м², %@', num(ar), name) : t('Весь фасад, %@ м²', num(ar)), h: sw(FACA, one && u.mat), b: [all ? [t('Только эту стену'), () => wallCard(o, false)] : [t('Весь дом так же'), () => dress(o, u.mat, true)], ...(undo ? [[t('Вернуть'), () => { undo(); undo = null; save(); wallCard(o, all); }]] : [])],
    on: e => $$('.sw button', e).forEach(b => b.onclick = () => dress(o, FACA[b.dataset.m][0], all)) });
}
const floorSet = (r, k) => { const src = M[k === 'concrete' ? 'floorC' : k] || M.oak, n = src.clone(); n.onBeforeCompile = src.onBeforeCompile; n.customProgramCacheKey = src.customProgramCacheKey; r.f.material = n; r.f.userData.mat = k; };
function floorCard(r) { mark(r.f); const cur = r.f.userData.mat === 'floorC' ? 'concrete' : r.f.userData.mat || 'oak', c = FLO.find(m => m[0] === cur) || FLO[0]; show({ t: about(r.a * c[2] * 1.07), s: t('%@, пол %@ м², запас 7%', t(r.n), num(r.a)), h: sw(FLO, cur), b: [[inside ? t('Выйти') : t('Войти в комнату'), () => inside ? leave() : enter(r)]], on: e => $$('.sw button', e).forEach(b => b.onclick = () => { const m = FLO[b.dataset.m][0]; floorSet(r, m); r.touched = true; pulse(); save(); if (!LIVE.demo) ask('floor', { room: r.id, mat: m }); floorCard(r); }) }); }
let pul = 0; const pulse = () => { pul = performance.now(); tick_(); R.shadowMap.needsUpdate = true; };

// ——— постройки
const built = [], boxes = [...EX]; const anim = [];
const foot = (o, x = o.position.x, z = o.position.z) => { const d = o.userData.dim, a = o.rotation.y, c = Math.abs(Math.cos(a)), s = Math.abs(Math.sin(a)), w = (d[0] * c + d[1] * s) / 2 + .25, h = (d[0] * s + d[1] * c) / 2 + .25; return [x - w, z - h, x + w, z + h]; };
const hit = (a, b) => a[0] < b[2] && a[2] > b[0] && a[1] < b[3] && a[3] > b[1];
/** углы постройки, как она повёрнута, с запасом `e` */
const corners = (o, x, z, e) => { const w = o.userData.dim[0] / 2 + e, h = o.userData.dim[1] / 2 + e, c = Math.cos(o.rotation.y), s = Math.sin(o.rotation.y); return [[-w, -h], [w, -h], [w, h], [-w, h]].map(([a, b]) => [x + a * c + b * s, z - a * s + b * c]); };
const quad = b => [[b[0], b[1]], [b[2], b[1]], [b[2], b[3]], [b[0], b[3]]];
/** два прямоугольника под любым углом не задевают друг друга */
const apart = (a, b) => [a, b].some(q => [0, 1].some(i => { const nx = q[i + 1][1] - q[i][1], nz = q[i][0] - q[i + 1][0], A = a.map(p => p[0] * nx + p[1] * nz), B = b.map(p => p[0] * nx + p[1] * nz); return Math.max(...A) <= Math.min(...B) || Math.max(...B) <= Math.min(...A); }));
const ok = (o, x, z) => {
  const f = foot(o, x, z), q = corners(o, x, z, .25), w = corners(o, x, z, .55);
  return q.every(p => inPoly(p, RING)) && !RING.some(p => inPoly(p, q)) && !trees.some(p => inPoly(p, w)) && !boxes.some(b => hit(f, b) && !apart(q, quad(b))) && !built.some(b => b !== o && hit(f, foot(b)) && !apart(q, corners(b, b.position.x, b.position.z, .25)));
};
const spot = (o, p, turns = [0, Math.PI / 2]) => { let best = null, bd = 1e9; const was = o.rotation.y, c = p || [Math.min(PL[2] - 6, HB[2] + 8.3), CZ + 3]; for (const rot of turns) { o.rotation.y = rot; for (let x = PL[0] + .5; x < PL[2] - .3; x += .7) for (let z = PL[1] + .5; z < ST - .2; z += .7) { const d = Math.hypot(x - c[0], z - c[1]) + (rot ? 1.2 : 0); if (d < bd && ok(o, x, z)) { bd = d; best = [x, z, rot]; } } } o.rotation.y = was; return best; };
/** встанет ли там, где стоит; нет – отодвинуть, сохранив поворот. false – места нет вовсе */
const fit = o => { const at = [o.position.x, o.position.z]; if (ok(o, ...at)) return true; const s = spot(o, at, [o.rotation.y]) || spot(o, at); if (!s) { say(t('Не хватает места. Уберите что‑нибудь или сделайте меньше.')); return false; } o.position.set(s[0], 0, s[1]); o.rotation.y = s[2]; say(t('Сюда нельзя, поставил рядом')); return true; };
function grow(o) { if (calm) { R.shadowMap.needsUpdate = true; return; } const t0 = performance.now(); o.children.forEach(m => m.scale.set(1, .001, 1)); anim.push(n => { const u = (n - t0) / 950; o.children.forEach((m, i) => { const k = Math.max(0, Math.min(1, u * 1.5 - i * .12)), e = 1 + 2.2 * (k - 1) ** 3 + 1.2 * (k - 1) ** 2; m.scale.set(1, Math.max(.001, k >= 1 ? 1 : e), 1); }); R.shadowMap.needsUpdate = true; return u < 1.5; }); }
const own = o => { S.add(o); built.push(o); o.traverse(m => { if (m.isMesh) m.userData.own = o; }); o.children.forEach(m => pick.push(m)); };
const outdoors = () => { if (inside) { inside = null; C.minDistance = 3; C.maxPolarAngle = 1.5; } };
const near = o => { const d = o.userData.dim; around(o.position.x, o.position.z, Math.max(tall() ? 13 : 9, Math.max(...d) * (tall() ? 2.9 : 2) + 4), Math.min(3, d[2] / 2)); };
function place(o, p, quiet) { outdoors(); const s = spot(o, p); if (!s) { say(t('Не хватает места. Уберите что‑нибудь или сделайте меньше.')); return null; } o.position.set(s[0], 0, s[1]); o.rotation.y = s[2]; own(o); grow(o); near(o); if (!quiet) setTimeout(() => objCard(o), 700); save(); return o; }
const drop = (o, q) => { S.remove(o); built.splice(built.indexOf(o), 1); for (let i = pick.length; i--;) if (pick[i].userData.own === o) pick.splice(i, 1); if (!q) { hide(); mark(null); sel = null; R.shadowMap.needsUpdate = true; say(t('Убрано'), [t('Вернуть'), () => { own(o); save(); R.shadowMap.needsUpdate = true; }]); } save(); };
const swap = (o, n) => { n.position.copy(o.position); n.rotation.y = o.rotation.y; n.userData.bid = o.userData.bid; drop(o, 1); if (!fit(n)) n = o; own(n); save(); pulse(); return n; };
const total = () => built.reduce((s, o) => s + cost(o.userData.q).sum, 0);
let first = true, saveT = 0;
/** сохранить сейчас; уходя со сцены – до ответа приложения */
const flush = () => { if (!saveT) return null; clearTimeout(saveT); saveT = 0; return ask('save', { state: state() }); };
const quit = async (kind, data) => { try { await flush(); } catch (_) { } return ask(kind, data); };
const save = () => {
  mask.draw(built.map(o => foot(o))); shel.draw(built.filter(o => ['gazebo', 'bath', 'canopy', 'garage', 'guest', 'shed', 'greenhouse', 'pergola'].includes(o.userData.id)).map(o => [...foot(o), o.userData.dim[2] * .92])); const b = $('#sm'); b.hidden = !built.length; b.textContent = built.length ? about(total()) : ''; if (first) return;
  clearTimeout(saveT); saveT = setTimeout(flush, 400);
};
const state = () => { const w = walls(), own = {}; w.forEach(x => own[x.userData.key] = x.userData.mat); const all = w.length && w.every(x => x.userData.mat === w[0].userData.mat); return { v: 1, season: sea, facade: all ? w[0].userData.mat : bands[0]?.userData.fm || 'plaster', walls: all ? {} : own, ...(LIVE.demo ? { floors: Object.fromEntries(H.rooms.filter(r => r.touched).map(r => [r.id, r.f.userData.mat])) } : {}), built: built.map(o => { const u = o.userData, p = inv([o.position.x, o.position.z]); return { id: u.id, name: u.name, dim: u.dim, mat: u.mat, x: +p[0].toFixed(3), y: +p[1].toFixed(3), r: +(-o.rotation.y * 180 / Math.PI - turn).toFixed(2), sum: cost(u.q).sum, ...(u.parts ? { parts: u.parts, bid: u.bid } : {}) }; }) }; };
const cname = (u, k) => u.id === 'ai' ? u.name : t(k ? k.name : u.name);
function objCard(o) {
  sel = o; mark(o); const u = o.userData, c = cost(u.q), k = CAT[u.id], d = u.dim.map(v => num(v)); const rows = c.rows.sort((a, b) => b[2] - a[2]), rest = rows.slice(3).reduce((s, r) => s + r[2], 0); if (rest) rows.splice(3, 99, ['Остальное', '', rest]); const ms = k && k.mats.length > 1 ? `<div class="ch">${k.mats.map(m => `<button data-m="${m}" class="${m === u.mat ? 'on' : ''}">${esc(t(MATN[m]))}</button>`).join('')}</div>` : '';
  show({ t: `${cname(u, k)}: ${about(c.sum)}`, s: (k && k.line ? t('%@ м, высота %@ м', d[0], d[2]) : t('%@ × %@ м, высота %@ м', d[0], d[1], d[2])) + '. ' + t('Тяните пальцем, чтобы передвинуть'), h: ms + `<div class="rs">${rows.map(r => `<div><span>${esc(t(r[0]))}${r[1] ? `<small>${esc(r[1])}</small>` : ''}</span><b>${rub(r[2])}</b></div>`).join('')}<div><span>${esc(t('Работа'))}</span><b>${rub(c.work)}</b></div></div><div class="to"><button data-a="-">${esc(t('Меньше'))}</button><button data-a="+">${esc(t('Больше'))}</button><button data-a="h">${esc(t('Выше'))}</button><button data-a="r">${esc(t('Поворот'))}</button><button data-a="x">${esc(t('Убрать'))}</button></div>`,
    on: e => { $$('.ch button', e).forEach(b => b.onclick = () => objCard(swap(o, make(u.id, u.dim, b.dataset.m)))); $$('.to button', e).forEach(b => b.onclick = () => { const a = b.dataset.a; tick_(); if (a === 'x') return drop(o); if (a === 'r') { const was = o.rotation.y; let i = 1; for (; i < 8; i++) { o.rotation.y = was + i * Math.PI / 4; if (ok(o, o.position.x, o.position.z)) break; } if (i > 7) { o.rotation.y = was; say(t('Не хватает места. Уберите что‑нибудь или сделайте меньше.')); } mark(o); pulse(); save(); return; } const f = a === '+' ? 1.15 : a === '-' ? 1 / 1.15 : 1, n = [...u.dim]; if (a === 'h') n[2] *= 1.15; else { n[0] *= f; if (!(k && k.line)) n[1] *= f; if (k && k.tree) n[2] *= f; } const r = n.map(v => Math.round(v * 10) / 10); if (u.id === 'ai') { const j = JSON.parse(JSON.stringify(u.parts)), g = a === 'h' ? 1 : f, hh = a === 'h' ? 1.15 : 1; (j.parts || []).forEach(p => { for (const q of ['x', 'z', 'w', 'd']) if (p[q] != null) p[q] *= g; for (const q of ['y', 'h']) if (p[q] != null) p[q] *= hh * (a === 'h' ? 1 : f); if (p.t != null) p.t *= g; }); return objCard(swap(o, makeParts(j))); } objCard(swap(o, make(u.id, r, u.mat))); }); } });
}
/** пример: своё – у своего дома */
const mine = what => [t('Сделать у себя'), () => quit('own', { what })];
const sumCard = () => { const L = built.map(o => [cname(o.userData, CAT[o.userData.id]), cost(o.userData.q).sum, o]); show({ t: about(total()), s: t('Всё, что построили. Цены примерные'), h: `<div class="rs ls">${L.map((l, i) => `<button data-i="${i}"><span>${esc(l[0])}</span><b>${rub(l[1])}</b></button>`).join('')}</div>`, b: [[t('В смету'), async () => { const r = await ask('estimate', { items: built.map(o => ({ name: cname(o.userData, CAT[o.userData.id]), sum: cost(o.userData.q).sum, dim: o.userData.dim })) }); if (r === 'demo') say(t('Это пример. У вашего дома постройки лягут в смету.'), mine('build')); else if (r !== 'kept') say(r === 'ok' ? t('Добавлено в смету') : t('Не получилось добавить. Попробуйте ещё раз.')); }]], on: e => $$('.ls button', e).forEach((b, i) => b.onclick = () => { const o = L[i][2]; near(o); objCard(o); }) }); };

// ——— сказать или написать
async function command(s0) {
  s0 = String(s0 || '').trim(); if (!s0) return ''; $('#q').value = ''; $('#q').blur(); document.body.classList.remove('kb');
  const w = understand(s0, { floors: NL, rooms: H.rooms.map(r => [r.n, t(r.n)]), selected: !!sel, built: built.map(o => o.userData.id) });
  // о какой постройке речь: названа – она, иначе выбранная
  const named = () => w.id ? sel?.userData.id === w.id ? sel : built.findLast(o => o.userData.id === w.id) : built.findLast(o => o.userData.id === 'ai' && s0.toLowerCase().includes(o.userData.name.toLowerCase().slice(0, 5))) || sel;
  if (w.do === 'xray') { setX(true); return 'ok'; } if (xray) await setX(false);
  if (w.do === 'season') { season(w.season); return 'ok'; }
  if (w.do === 'view') { view(w.n); return 'ok'; }
  if (w.do === 'room') { enter(H.rooms[w.room]); return 'ok'; }
  if (w.do === 'facade') { if (inside) leave(); const o = walls().sort((a, b) => b.userData.area - a.userData.area)[0]; if (!o) return ''; undo = null; w.mat ? dress(o, w.mat, true) : wallCard(o, true); to(...HOME()); return 'ok'; }
  if (w.do === 'remove') {
    const o = named(); if (o) drop(o); else say(w.id ? t('Такой постройки на участке нет') : t('Нажмите на то, что убрать')); return 'ok';
  }
  if (w.do === 'show') { const o = named(); near(o); objCard(o); return 'ok'; }
  if (w.do === 'act') { const o = named(); if (o) { objCard(o); $(`[data-a="${w.act}"]`, card).click(); } else say(w.id ? t('Такой постройки на участке нет') : t('Сначала нажмите на постройку')); return 'ok'; }
  if (w.do === 'build') return buildCat(w.o) ? 'ok' : '';
  offer(s0, w.like); return 'ask';
}
/** чего нет в списке, собирает ИИ, цена – до нажатия; `like` – похожая готовая */
function offer(text, like) {
  const near = like && [t('Готовая: %@', t(CAT[like.id].name).toLowerCase()), () => { hide(); buildCat(like); }];
  show({ t: text[0].toUpperCase() + text.slice(1), s: LIVE.demo ? t('Это пример. У вашего дома Ника соберёт и такое.') : near ? t('Точно такой в готовых нет. Соберу по вашим словам или поставлю похожую.') : t('В готовых такого нет. Соберу модель по вашим словам и посчитаю.'),
    b: [LIVE.demo ? mine('build') : [LIVE.buildPrice ? t('Собрать · %@', LIVE.buildPrice) : t('Собрать'), () => invent(text, like)], ...(near ? [near] : [])] });
}
function buildCat(o) {
  const c = CAT[o.id], d = [...c.def], far = Math.hypot(PW, PD), long = c.line ? 0 : o.id === 'path' ? 1 : -1;
  if (o.size) { d[0] = o.size[0]; d[1] = o.size[1]; } else if (o.len) { if (long >= 0) d[long] = o.len; else if (c.tree) d[2] = o.len; } if (o.h) d[2] = o.h;
  const asked = [...d]; d[0] = Math.max(.3, Math.min(d[0], long === 0 ? far : 16)); d[1] = Math.max(.05, Math.min(d[1], long === 1 ? far : 16)); d[2] = Math.max(.1, Math.min(d[2], c.tree ? 18 : 9));
  const mt = o.mat && c.mats.includes(o.mat) ? o.mat : c.mats[0]; let first = make(o.id, d, mt);
  // длинный забор или дорожка не встаёт целиком – самый длинный, какой помещается
  while (long >= 0 && d[long] > 2 && !spot(first)) { d[long] = Math.max(2, Math.floor(d[long] * 9) / 10); first = make(o.id, d, mt); }
  const cut = [0, 1, 2].find(i => asked[i] > d[i] + .05), n = Math.min(12, o.n || 1), less = cut !== undefined ? t('%@ м', num(d[cut])) : o.n > n ? n + ' ' + t('шт') : '';
  say(less ? t('Поставлю %@: больше не помещается', less) : t('Ставлю: %@', t(c.name).toLowerCase()));
  let last = null; for (let i = 0; i < n; i++) { last = place(i ? make(o.id, d, mt) : first, null, i < n - 1); if (!last) break; } return last;
}
async function invent(text, like) {
  hide(); wait(t('Собираю постройку')); let r = null; try { r = await ask('build', { text }); } catch (_) { } wait('');
  if (r && Array.isArray(r.parts) && r.parts.length) return arrive(r);
  // пополнить или разрешить ИИ и нажать ту же кнопку: просьба остаётся
  if (r?.quiet) return offer(text, like);
  say(r?.error || t('Не получилось собрать. Скажите чуть подробнее, например размер и материал.'), [t('Ещё раз'), () => invent(text, like)]);
}
/** постройка ИИ: встала и сохранена – приложение перестаёт её беречь (`bid`) */
const arrive = (r, quiet) => { const o = makeParts(r); o.userData.bid = r.id; return place(o, null, quiet); };

// ——— съёмка двора: золотая волна
let scan = null; function wave(done) { hide(); mark(null); if (calm) { G.uR.value = 200; return done?.(); } const n = performance.now(); scan = { s: n, done }; const cx = GATEX + 14, z = ST - 4; G.uC.value.set(cx, z); G.uR.value = 0; C.autoRotate = false; to([cx + 6, 1.75, ST + 3], [cx - 4, 1.5, CZ + 5], 10, 58); document.body.classList.add('sc'); $('#sn').hidden = false; setTimeout(() => to([PL[0] + 4, 1.75, ST + 1.2], [HB[0] + 7, 1.8, CZ + 3], 3900, 58), 900); setTimeout(() => to(...HOME(), 2600), 5000); }
const yardFacts = () => { const a = YARD?.area || PW * PD, fence = YARD?.length || 2 * (PW + PD); return [[t('Участок'), t('%@ соток', num(a / 100))], [t('Забор'), t('%@ м', num(fence, 0))], ...(NODECK ? [] : [[t('Терраса'), t('%@ м²', num(YARD?.terraceArea || (DECK[2] - DECK[0]) * (DECK[3] - DECK[1]), 0))]]), ...(trees.length ? [[t('Деревья'), num(trees.length, 0)]] : [])]; };
const yardCard = () => show({ t: t('Двор в телефоне'), s: YARD ? '' : LIVE.demo ? t('Обошли забор с телефоном, и двор уже здесь') : t('Размеры примерные. Снимите двор, и они станут точными.'), h: `<div class="rs">${yardFacts().map(r => `<div><span>${esc(r[0])}</span><b>${esc(r[1])}</b></div>`).join('')}</div>`, b: [[t('Построить здесь'), () => tap({ object: ground, point: new T.Vector3(Math.min(PL[2] - 6, HB[2] + 8), 0, CZ + 4) })], LIVE.demo ? mine('scan') : [YARD ? t('Снять ещё раз') : t('Снять двор'), scanYard]] });
async function scanYard() { if (xray) await setX(false); await quit('scan'); }

// ——— касания
const ray = new T.Raycaster(), mp = new T.Vector2(), at = e => { const r = cv.getBoundingClientRect(); mp.set((e.clientX - r.left) / r.width * 2 - 1, -(e.clientY - r.top) / r.height * 2 + 1); ray.setFromCamera(mp, cam); }, floor0 = new T.Plane(new T.Vector3(0, 1, 0), 0);
const vis = o => { for (let q = o; q; q = q.parent) if (!q.visible) return false; return true; };
const shot = () => ray.intersectObjects(xray ? N.pick.filter(o => N.ok(o.userData)) : pick.filter(o => vis(o) && !(inside && ['wall', 'roof', 'lawn', 'tree'].includes(o.userData.k))), false).find(h => h.object.userData.k !== 'tree' || h.distance < 60);
let dn = null, dr = null; const fingers = new Set();
cv.addEventListener('pointerdown', e => { fingers.add(e.pointerId); C.autoRotate = false; dn = fingers.size > 1 ? null : { x: e.clientX, y: e.clientY, t: performance.now() }; if (sel && fingers.size === 1 && !inside && !xray) { at(e); const h = shot(); if (h && h.object.userData.own === sel) { const p = new T.Vector3(); if (!ray.ray.intersectPlane(floor0, p)) return; dr = { o: sel, dx: sel.position.x - p.x, dz: sel.position.z - p.z, m: 0, from: sel.position.clone() }; mark(sel); C.enabled = false; try { cv.setPointerCapture(e.pointerId); } catch (_) { } } } }, true);
cv.addEventListener('pointermove', e => { if (!dr) return; at(e); const p = new T.Vector3(); if (!ray.ray.intersectPlane(floor0, p)) return; const x = p.x + dr.dx, z = p.z + dr.dz; if (Math.hypot(x - dr.o.position.x, z - dr.o.position.z) > .02) dr.m = 1; dr.x = x; dr.z = z; const good = ok(dr.o, x, z); dr.o.position.set(x, .12, z); hm.color.set(good ? 0xffc400 : 0xff3b2a); el.color.set(good ? 0xffd23a : 0xff5a48); dr.g = good; if (marked) hl.position.copy(dr.o.position).sub(marked.at); R.shadowMap.needsUpdate = true; });
cv.addEventListener('pointerup', e => { fingers.delete(e.pointerId); if (dr) { const d = dr; dr = null; C.enabled = true; d.o.position.y = 0; hm.color.set(0xffc400); el.color.set(0xffd23a); if (d.m) { if (!fit(d.o)) d.o.position.copy(d.from); mark(d.o); pulse(); save(); return; } } if (!dn || performance.now() - dn.t > 420 || Math.hypot(e.clientX - dn.x, e.clientY - dn.y) > 9) return; dn = null; at(e); tap(shot()); });
cv.addEventListener('pointercancel', e => { fingers.delete(e.pointerId); if (dr) { dr.o.position.copy(dr.from); R.shadowMap.needsUpdate = true; mark(dr.o); hm.color.set(0xffc400); el.color.set(0xffd23a); } dr = null; C.enabled = true; });
const LIST = ['gazebo', 'bath', 'pool', 'bbq', 'deck', 'greenhouse', 'fence', 'canopy', 'firepit', 'fountain', 'swing', 'play', 'bed', 'tree', 'birch', 'lamp', 'path', 'pond', 'pergola', 'guest', 'garage', 'arch', 'bridge', 'sport', 'bench', 'dog', 'shed'];
function tap(h) {
  if (!h) { hide(); mark(null); sel = null; return; } const o = h.object, u = o.userData; pulse(); if (xray) return netPick(u); if (u.own) return objCard(u.own); sel = null;
  if (u.k === 'wall') { undo = null; return wallCard(o, false); }
  if (u.k === 'window') { if (inside) return; mark(o); const r = H.rooms.find(r => r.id === u.id); return show({ t: t(u.room), s: t('Окно %@ × %@ м', num(u.w), num(u.h)), b: [[t('Войти'), () => enter(r)]] }); }
  if (u.k === 'roof') return view(u.l);
  if (u.k === 'room') return floorCard(H.rooms.find(r => r.f === o));
  if (u.k === 'gate' || u.k === 'door') { const n = u.node; n.userData.open = !n.userData.open; const op = n.userData.open, t0 = performance.now(); n.userData.p0 ??= n.position.clone(); n.userData.r0 ??= n.rotation.y; const P = n.userData.p0; anim.push(q => { const k = ease(Math.min(1, (q - t0) / 900)); if (u.k === 'gate') { const s = op ? 1 - .93 * k : .07 + .93 * k; n.scale.y = s; n.position.y = P.y + u.h / 2 * (1 - s); } else { const a = (op ? k : 1 - k) * 1.5; n.rotation.y = n.userData.r0 - a; n.position.set(P.x - u.w / 2 * (1 - Math.cos(a)), P.y, P.z + u.w / 2 * Math.sin(a)); } R.shadowMap.needsUpdate = true; return k < 1; }); return; }
  if (u.k === 'tree') return show({ t: t('%@, %@ м', t(u.n), num(u.h, 0)), s: YARD ? t('Дерево из вашей съёмки') : '', b: [[t('Посадить ещё'), () => { const k = u.n === 'Сосна' ? 'tree' : 'birch'; place(make(k, CAT[k].def), [u.x + 4, u.z + 3]); }]] });
  if (u.k === 'lawn') { const p = [h.point.x, h.point.z]; hl.clear(); const r = new T.Mesh(new T.RingGeometry(.5, .62, 40), new T.MeshBasicMaterial({ color: 0xffc400, transparent: true })); r.rotation.x = -Math.PI / 2; r.position.set(p[0], .05, p[1]); hl.add(r); show({ t: t('Что здесь построить?'), s: t('Нажмите или скажите своё'), h: `<div class="ch gr">${LIST.map(k => `<button data-k="${k}">${esc(t(CAT[k].name))}</button>`).join('')}</div>`, on: e => $$('.gr button', e).forEach(b => b.onclick = () => { hide(); place(make(b.dataset.k, CAT[b.dataset.k].def), p); }) }); }
}

// ——— кнопки
$$('#vw button').forEach(b => b.onclick = () => { tick_(); b.dataset.v === 'p' ? quit('plan') : view(+b.dataset.v); }); $('#xr').onclick = () => { tick_(); setX(!xray); }; $('#sc').onclick = () => { tick_(); YARD || LIVE.demo ? yardCard() : scanYard(); }; $('#sm').onclick = sumCard; $('#bk').onclick = () => inside ? leave() : xray ? setX(false) : quit('close');
$('#f').onsubmit = e => { e.preventDefault(); command($('#q').value); }; $('#q').onfocus = () => document.body.classList.add('kb'); $('#q').onblur = () => setTimeout(() => document.body.classList.remove('kb'), 150);
$('#mic').onclick = async () => { tick_(); $('#mic').classList.add('on'); let s = null; try { s = await ask('voice'); } catch (_) { } $('#mic').classList.remove('on'); if (s) command(s); };
$('#hp').innerHTML = HINT.map(h => `<button>${esc(t(h[0]))}</button>`).join(''); $$('#hp button').forEach((b, i) => b.onclick = () => { tick_(); command(HINT[i][1]); });
$('#ex').hidden = !LIVE.demo; $('#ex').textContent = t('Пример'); $('#q').placeholder = t('Скажите, что построить'); $('#sc span').textContent = t('Снять двор'); $('#xr span').textContent = t('Рентген'); $('#ld span').textContent = t('Строю ваш дом'); $('#bk').ariaLabel = t('Назад'); $('#mic').ariaLabel = t('Сказать'); document.documentElement.lang = LOC.slice(0, 2);
const size = () => { const w = innerWidth, h = innerHeight; R.setSize(w, h, false); pipe.size(Math.floor(w * pr), Math.floor(h * pr)); mirror.size(w * pr * .5, h * pr * .5); cam.aspect = w / h; cam.updateProjectionMatrix(); }; addEventListener('resize', size); size();

// ——— кадр
let last = performance.now(), slow = 0, vo = 0, asleep = false, booted = false;
function tick(n) {
  if (asleep) return; requestAnimationFrame(tick); const dt = Math.min(.1, (n - last) / 1000); last = n; ldt = dt; G.uT.value += dt; fr++;
  // телефон не успевает – картинка сама становится легче
  if (fr > 60 && !document.hidden && !low) { slow += dt > .034 ? 1 : -1; slow = Math.max(-60, slow); if (slow > 45) { slow = 0; tier++; if (rs < 2) rs = 2; else if (pr > 1.1) { pr = Math.max(1, pr - .3); R.setPixelRatio(pr); size(); } if (tier === 3) { G.uSoft.value = 0; } if (tier === 4) G.uPom.value = 0; if (tier === 5) field.children[2] && (field.children[0].visible = false); ask('tier', { tier: Math.min(tier, 4) }); } }
  if (seaGo) { const u = Math.min(1, (n - seaGo.s) / 1800), e = ease(u); seaSet(...seaGo.a.map((x, i) => x + (seaGo.b[i] - x) * e)); setTime(time, u >= 1); if (u >= 1) { seaGo = null; probeAt = -9; } }
  if (fly) { const u = Math.min(1, (n - fly.s) / fly.ms), e = ease(u); cam.position.lerpVectors(fly.p0, fly.p1, e); C.target.lerpVectors(fly.t0, fly.t1, e); cam.fov = fly.f0 + (fly.f1 - fly.f0) * e; cam.updateProjectionMatrix(); if (u >= 1) fly = null; }
  let mv = false; const mvTo = (i, j, g) => { const d = g - lift[i][j]; if (Math.abs(d) > .001) { lift[i][j] += d * (calm ? 1 : Math.min(1, dt * 4.2)); mv = true; } else lift[i][j] = g; return lift[i][j]; };
  for (let i = 0; i < NL; i++) { const a = mvTo(i, 0, i > cut ? 1 : 0), b = mvTo(i, 1, i >= cut ? 1 : 0); H.g[i].position.y = a * a * 19; H.g[i].visible = a < .96 && !(xray && cut < NL && i < cut); H.roof[i].position.y = Math.max(a, b) ** 2 * 20.5; H.roof[i].visible = Math.max(a, b) < .96; } if (mv) R.shadowMap.needsUpdate = true;
  for (let i = anim.length; i--;) if (!anim[i](n)) anim.splice(i, 1);
  if (scan) { const u = Math.max(0, n - scan.s) / 7600; G.uR.value = u < 1 ? Math.pow(u, 1.35) * 76 * Math.max(1, K) : 200; const p = Math.min(100, Math.round(u * 106)); $('#sn b').textContent = p + '%'; const f = yardFacts(); $('#sn span').textContent = f[Math.min(f.length - 1, Math.floor(u * f.length))].join(' '); if (u >= 1) { const d = scan.done; scan = null; $('#sn').hidden = true; document.body.classList.remove('sc'); d && d(); } }
  { const k = (n - pul) / 500; hm.opacity = k < 1 ? .5 - .28 * k : .2 + .04 * Math.sin(n / 300); }
  if (H.chimney) { const p = smoke.geometry.attributes.position; smo.forEach((s, i) => { s.t += dt * .055; if (s.t > 1) s.t -= 1; p.setXYZ(i, H.chimney[0] + Math.sin(s.t * 7 + i) * .25 * s.t + s.t * 2.6, ROOF1 + 1.8 + s.t * 7, H.chimney[1] + Math.cos(i * 2.1) * .4 * s.t); }); p.needsUpdate = true; smoke.material.opacity = .1 * (1 - night * .4); }
  birds.forEach(b => { const q = G.uT.value * .11 + b.userData.o * .12; b.position.set(CX + Math.cos(q) * (38 + b.userData.o * 2), 21 + b.userData.o * .6 + Math.sin(q * 3), CZ + Math.sin(q) * 34); b.rotation.y = -q; b.rotation.z = .25; b.scale.set(1, 1 + 4 * Math.sin(G.uT.value * 8 + b.userData.o * 3), 1); b.visible = night < .6 && !xray; });
  M.fire.opacity = .75 + .25 * Math.sin(n / 70);
  { const o = tall() ? (card.classList.contains('on') ? card.offsetHeight * .5 : 62) : 0; vo += (o - vo) * Math.min(1, dt * 7); cam.setViewOffset(innerWidth, innerHeight, 0, vo, innerWidth, innerHeight); }
  C.update(); clearView(n); if (!inside && cam.position.y < .5) cam.position.y = .5; draw(); if (Math.abs(time - probeAt) > .35 && G.uR.value > 199 && fr % 20 === 0) probe(); if (!booted && fr > 2) { booted = true; ask('ready'); }
}
// постройки прошлого раза
for (const b of LIVE.state?.built || []) { try { const o = b.parts ? makeParts(b.parts) : CAT[b.id] ? make(b.id, b.dim, b.mat) : null; if (!o) continue; const p = fwd([b.x, b.y]); o.position.set(p[0], 0, p[1]); o.rotation.y = -(b.r + turn) * Math.PI / 180; own(o); } catch (_) { } }
H.rooms.forEach(r => { if (LIVE.state?.floors?.[r.id]) r.touched = true; }); if (LIVE.state?.season && SEA[LIVE.state.season]) { sea = LIVE.state.season; seaSet(...SEA[sea].slice(1)); }
if (tier >= 3) G.uSoft.value = 0; if (tier >= 4) G.uPom.value = 0;
Promise.all(load).then(() => {
  setPBR(true, floors()); setTime(time, true); save(); first = false; $('#ld').classList.add('off'); const p = HOME(); cam.position.set(...p[0]); C.target.set(...p[1]); G.uC.value.set(CX, CZ); G.uR.value = 0;
  const s = performance.now(), go = LIVE.open; anim.push(n => { const u = calm ? 1 : Math.max(0, n - s) / 3000; G.uR.value = u < 1 ? Math.pow(u, 1.5) * 80 * Math.max(1, K) : 200; if (u >= 1) { if (LIVE.only) return false; for (const b of LIVE.builds || []) if (arrive(b, !!go)) say(t('Готово: %@', b.name)); if (go === 'xray') setX(true); else if (go === 'scan') YARD || LIVE.demo ? wave(yardCard) : scanYard(); else if (go === 'build') { say(t('Скажите, что построить. Например: баня из бревна')); $('#mic').classList.add('call'); setTimeout(() => $('#mic').classList.remove('call'), 6000); } else if (go) command(go); else if (LIVE.hint) say(t('Крутите пальцем. Нажмите стену, окно или траву.')); } return u < 1; });
  if (LIVE.only) setX(true);
  requestAnimationFrame(tick);
}).catch(e => ask('fail', { text: String(e) }));
/** что умеет приложение: голосом Ники, кнопками, при уходе в фон */
window.LiveStudio = { command, say, xray: setX, view, season, wave: () => wave(yardCard), sleep() { flush(); asleep = true; }, wake() { if (!asleep) return; asleep = false; last = performance.now(); requestAnimationFrame(tick); }, state, photo() { draw(); return cv.toDataURL('image/jpeg', .9); } };
if (window.LIVE_TEST) window.__S = { G, C, H, cam, T, M, view, setX, setTime, season, seaSet, SEA, enter, tap, to, built, get N() { return N; }, netPick, ground, HOME, stop() { }, command, wave, place, make, CAT, state, setSea: k => { sea = k; seaSet(...SEA[k].slice(1)); setTime(time, true); } };
