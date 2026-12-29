// «Смета дома»: a house described by a few choices (size, floors, foundation, walls, roof, facade, finish, engineering)
// becomes a full estimate — real quantities from the geometry, works with their materials, machines by the shift,
// delivery by the trip — priced by the city's weekly price book (real offers with links). The answer has the same
// shape as «Смета по документам», so the app shows it with the same screen, purchase list and commercial proposal.
import fs from 'node:fs';
import path from 'node:path';
import { config } from './config.js';
import { ApiError } from './util.js';
import { cityDemand } from './city-demand.js';
import { normalizePlace } from './market.js';
import { CATALOG, BY_CODE, OVERHEAD, regionFactor } from './house-catalog.js';
import { totals, taxOptions } from './smeta.js';

// ---------- input ----------

const pick = (v, allowed, d) => (allowed.includes(v) ? v : d);
const clamp = (v, min, max, d) => { const x = Number(v); return Number.isFinite(x) ? Math.min(Math.max(x, min), max) : d; };

/** Фундаменты сочетаются: сваи + плита, сваи + лента, лента + плита, УШП на сваях. Столбчатый — только отдельно. */
export const FOUNDATIONS = ['strip', 'slab', 'ushp', 'piles', 'bored', 'columns'];
export const ROOFS = ['gable', 'hip', 'half_hip', 'tent', 'shed', 'mansard', 'cross', 'flat'];
export const COVERS = ['metaltile', 'softroof', 'profroof', 'seamroof', 'ceramic', 'cement', 'composite', 'ondulin', 'pvc', 'bitumen'];
export const FACADES = ['bark', 'stone', 'paint', 'facing', 'clinker', 'siding', 'metal_siding', 'fibrocement', 'porcelain', 'planken', 'none'];
const VENT = new Set(['siding', 'metal_siding', 'fibrocement', 'porcelain', 'planken']);
const WET = new Set(['bark', 'stone', 'paint', 'clinker']);
/** Толщины стен, мм: первая в списке WALL[...].mm — по умолчанию. */
export const THICK = {
  gasblock: [200, 250, 300, 375, 400, 500], foam: [200, 300, 400], polystyrene: [250, 300, 375], keramzit: [190, 390],
  arbolit: [200, 300, 400], brick: [250, 380, 510, 640], ceramic: [250, 380, 440, 510], icf: [250, 300],
  sip: [174, 224], frame: [150, 200], timber: [150, 200], log: [200, 220, 240, 260],
};
function wallThick(walls, mm) { const v = Math.round(Number(mm)); return (THICK[walls].includes(v) ? v : WALL[walls].mm) / 1000; }

export function cleanParams(body = {}) {
  const e = body.engineering || {};
  const floors = Math.round(clamp(body.floors, 1, 3, 1));
  // Высота каждого этажа — 2,2…8 м (второй свет, гараж, мастерская); старые версии присылают одну floorHeight.
  const base = clamp(body.floorHeight, 2.2, 8, 2.8);
  const given = Array.isArray(body.floorHeights) ? body.floorHeights : [];
  const floorHeights = Array.from({ length: floors }, (_, i) => r2(clamp(given[i], 2.2, 8, base)));
  let fset = (Array.isArray(body.foundations) && body.foundations.length ? body.foundations : [body.foundation])
    .map((f) => ({ piles_screw: 'piles', piles_bored: 'bored' }[f] || f)).filter((f) => FOUNDATIONS.includes(f));
  fset = [...new Set(fset)];
  if (!fset.length) fset = ['strip'];
  if (fset.includes('ushp')) fset = fset.filter((f) => f !== 'slab' && f !== 'strip'); // УШП — сама плита
  if (fset.includes('piles') && fset.includes('bored')) fset = fset.filter((f) => f !== 'piles'); // один вид свай
  if (fset.includes('columns') && fset.length > 1) fset = fset.filter((f) => f !== 'columns'); // столбы — только отдельно
  const b = body.basement === true ? { on: true } : (body.basement || {});
  const basement = b.on === true
    ? { on: true, height: r2(clamp(b.height, 2.2, 8, 2.7)), walls: pick(b.walls, ['monolith', 'fbs'], 'monolith'), insulate: b.insulate !== false }
    : { on: false, height: 0, walls: 'monolith', insulate: false };
  const walls = pick(body.walls, Object.keys(WALL), 'gasblock');
  const roof = pick(body.roof, ROOFS, 'gable');
  const fi = body.facadeInsulation || {};
  const p = {
    length: clamp(body.length, 4, 40, 12), width: clamp(body.width, 4, 30, 10),
    floors, floorHeights, floorHeight: floorHeights[0], basement,
    foundations: fset, foundation: fset[0],
    walls, wallThick: wallThick(walls, body.wallThick),
    slabs: pick(body.slabs, ['monolith', 'hollow', 'wood'], 'monolith'),
    roof, roofCover: pick(body.roofCover, COVERS, roof === 'flat' ? 'pvc' : 'metaltile'),
    pitch: clamp(body.pitch, roof === 'shed' ? 5 : 10, 60, roof === 'shed' ? 15 : 30),
    roofInsulation: pick(body.roofInsulation, ['attic', 'roof', 'none'], roof === 'mansard' ? 'roof' : 'attic'),
    facade: pick({ plaster: 'bark' }[body.facade] || body.facade, FACADES, 'bark'),
    facadeInsulation: { material: pick(fi.material, ['none', 'wool', 'eps'], 'none'), thickness: pick(Number(fi.thickness), [50, 100, 150, 200], 100) },
    sound: { partitions: body.sound?.partitions === true, slabs: body.sound?.slabs === true },
    finish: pick(body.finish, ['shell', 'rough', 'turnkey'], 'rough'),
    engineering: {
      electric: e.electric !== false, water: e.water !== false,
      sewer: pick(e.sewer, ['septic', 'central', 'none'], 'septic'),
      heating: pick(e.heating, ['gas', 'electric', 'none'], 'gas'),
      well: e.well === true,
    },
    bathrooms: body.bathrooms == null ? null : Math.round(clamp(body.bathrooms, 0, 6, 1)),
    city: String(body.city ?? '').trim().slice(0, 60) || 'Москва',
    title: String(body.title ?? '').trim().slice(0, 120),
    options: { ...taxOptions(body.options || {}), contingencyPct: clamp(body.options?.contingencyPct, 0, 30, 5), deliveryPct: 0, deliveryMode: 'lines' },
    region: String(body.region ?? '').trim().slice(0, 80),
  };
  if (p.roof !== 'flat' && (p.roofCover === 'pvc' || p.roofCover === 'bitumen')) p.roofCover = 'metaltile';
  if (p.roof === 'flat' && p.roofCover !== 'pvc') p.roofCover = 'bitumen'; // плоская: ПВХ‑мембрана или наплавляемая
  if (p.width > p.length) [p.length, p.width] = [p.width, p.length];
  return p;
}

const r2 = (x) => Math.round(x * 100) / 100;
const fine = (x) => Math.round(x * 10_000) / 10_000;
const up = (x) => Math.ceil(x - 1e-9);
/** Bought whole: pieces, bags, packs, sets. */
const COUNTABLE = /^(шт|мешок|упак|компл|рулон|лист)/i;
/** Число в пояснении — по‑русски, с запятой. */
const n = (x) => String(r2(x)).replace('.', ',');

// ---------- geometry → quantities ----------

const WALL = {
  gasblock: { title: 'газобетон D500', mm: 400, heavy: true },
  foam: { title: 'пеноблок D600', mm: 300, heavy: true },
  polystyrene: { title: 'полистиролбетон D500', mm: 300, heavy: true },
  keramzit: { title: 'керамзитобетонный блок', mm: 390, heavy: true },
  arbolit: { title: 'арболит', mm: 300, heavy: true },
  brick: { title: 'кирпич', mm: 510, heavy: true },
  ceramic: { title: 'керамоблок', mm: 380, heavy: true },
  icf: { title: 'монолит в несъёмной опалубке', mm: 250, heavy: true },
  sip: { title: 'СИП‑панели', mm: 174, heavy: false },
  frame: { title: 'каркас с утеплением', mm: 200, heavy: false },
  timber: { title: 'брус', mm: 150, heavy: false },
  log: { title: 'оцилиндрованное бревно', mm: 220, heavy: false },
};
const LABEL = {
  roof: { gable: 'двускатная', hip: 'вальмовая', half_hip: 'полувальмовая', tent: 'шатровая', shed: 'односкатная', mansard: 'мансардная (ломаная)', cross: 'многощипцовая', flat: 'плоская' },
  roofCover: { metaltile: 'металлочерепица', softroof: 'гибкая черепица', profroof: 'профнастил', seamroof: 'фальцевая', ceramic: 'керамическая черепица', cement: 'цементно‑песчаная черепица', composite: 'композитная черепица', ondulin: 'ондулин', pvc: 'ПВХ‑мембрана', bitumen: 'наплавляемая мембрана в 2 слоя' },
  facade: { bark: 'штукатурка «короед»', stone: 'штукатурка «камешковая»', paint: 'фасадная покраска', facing: 'облицовочный кирпич', clinker: 'клинкерная плитка', siding: 'виниловый сайдинг', metal_siding: 'металлосайдинг', fibrocement: 'фиброцементные панели', porcelain: 'керамогранит на подсистеме', planken: 'планкен', none: 'без отделки' },
  finish: { shell: 'коробка', rough: 'черновая (white box)', turnkey: 'под ключ' },
};
const COVER_CODE = { metaltile: 'metaltile', softroof: 'softroof', profroof: 'profroof', seamroof: 'seamroof', ceramic: 'ceramic_roof', cement: 'cement_roof', composite: 'composite_roof', ondulin: 'ondulin' };

/** Фундамент словами: сочетания называются так, как их называют строители. */
export function foundationLabel(p) {
  const has = (f) => p.foundations.includes(f);
  const pile = has('bored') ? 'буронабивные сваи' : has('piles') ? 'винтовые сваи' : '';
  if (p.basement?.on) return `плита и стены цокольного этажа (${p.basement.walls === 'fbs' ? 'блоки ФБС' : 'монолит'})${pile ? ` на сваях (${pile})` : ''}`;
  if (has('ushp')) return pile ? `УШП на сваях (${pile})` : 'утеплённая шведская плита (УШП)';
  if (has('slab') && has('strip')) return pile ? `лента с плитой на сваях (${pile})` : 'лента с монолитной плитой';
  if (has('slab')) return pile ? `свайно‑плитный (${pile} + монолитная плита)` : 'монолитная плита';
  if (has('strip')) return pile ? `свайно‑ростверковый (${pile} + лента)` : 'ленточный';
  if (has('columns')) return 'столбчатый';
  return has('bored') ? 'буронабивные сваи с монолитным ростверком' : 'винтовые сваи';
}

/** All quantities of the house, each with how it was counted (shown as «основание» in the estimate). */
export function geometry(p) {
  const { length: L, width: W, floors: F } = p;
  const Hs = p.floorHeights || Array(F).fill(p.floorHeight || 2.8);
  const H = Hs.reduce((a, b) => a + b, 0); // сумма высот надземных этажей
  const wall = { ...WALL[p.walls], thick: p.wallThick ?? WALL[p.walls].mm / 1000 };
  const P = 2 * (L + W), S0 = L * W;
  const rad = (p.pitch * Math.PI) / 180, tan = Math.tan(rad);
  const over = 0.5, plan = (L + 2 * over) * (W + 2 * over);
  const gableTri = 0.5 * W * (W / 2) * tan; // один фронтон двускатной
  let roofArea = 0, gables = 0, gutters = 0, complex = false;
  switch (p.roof) {
    case 'flat': roofArea = S0 + 0.6 * P; gables = 0.6 * P; break; // парапет 0,6 м — та же стена
    case 'gable': roofArea = plan / Math.cos(rad); gables = 2 * gableTri; gutters = 2 * (L + 2 * over); break;
    case 'hip': case 'tent': roofArea = plan / Math.cos(rad); gutters = 2 * (L + W + 4 * over); complex = true; break;
    case 'half_hip': roofArea = (plan / Math.cos(rad)) * 1.03; gables = gableTri; gutters = 2 * (L + 2 * over) + W; complex = true; break;
    case 'shed': roofArea = plan / Math.cos(rad); gables = (L + W) * W * tan; gutters = L + 2 * over; break; // высокая стена + два треугольных торца
    case 'mansard': roofArea = plan * 1.55; gables = 2 * (W * 2.4 * 0.85 + 0.5 * (W * 0.5) * (W * 0.25) * Math.tan(Math.PI / 6)); gutters = 2 * (L + 2 * over); complex = true; break;
    case 'cross': roofArea = (plan / Math.cos(rad)) * 1.22; gables = 3 * gableTri; gutters = 2 * (L + W + 4 * over) * 0.9; complex = true; break;
    default: roofArea = plan / Math.cos(rad);
  }
  const attic = p.roof === 'mansard' ? r2(S0 * 0.75) : 0; // жилая мансарда
  const basement = p.basement?.on ? S0 : 0;
  const above = S0 * F;
  const area = above + attic + basement;
  const windows = r2((above + attic) * 0.14 + basement * 0.04);
  const extDoors = area > 120 ? 2 : 1;
  const intDoors = Math.max(2, Math.round(area / 14));
  const bearing = S0 > 60 ? L : 0; // one inner bearing wall along the house
  const extGross = P * H + gables;
  const extNet = Math.max(extGross - (above + attic) * 0.14 - extDoors * 2.1, 0); // окна цоколя — в стенах цоколя
  const partitionLen = 0.35 * S0;
  const partitions = Math.max(partitionLen * H + (attic ? partitionLen * 0.6 * 2.3 : 0) + (basement ? 0.2 * S0 * p.basement.height : 0) - intDoors * 1.6, 0);
  // Полы, стяжка и потолки — внутри стен: без наружных, несущей и перегородок. Площадь дома остаётся по наружным размерам.
  const innerThick = !wall.heavy ? wall.thick : p.walls === 'brick' || p.walls === 'ceramic' ? 0.38 : Math.min(wall.thick, 0.3);
  const within = (t, tIn, part) => Math.max((L - 2 * t) * (W - 2 * t) - (bearing ? (L - 2 * t) * tIn : 0) - part * 0.1, 0);
  const floorIn = within(wall.thick, innerThick, partitionLen);
  const basementIn = basement ? within(p.basement.walls === 'fbs' ? 0.4 : 0.3, p.basement.walls === 'fbs' ? 0.4 : 0.3, 0.2 * S0) : 0;
  const usable = floorIn * F + (attic ? floorIn * 0.75 : 0) + basementIn;
  // Лестницы: одна на каждый подъём, на высокий этаж (выше 4 м) — два марша.
  const flights = [...Hs.slice(0, attic ? F : F - 1), ...(basement ? [p.basement.height] : [])].reduce((t, h) => t + up(h / 4), 0);
  const bathrooms = p.bathrooms ?? Math.max(1, Math.round(area / 70));
  return { L, W, F, H, Hs, P, S0, area, above, attic, basement, gables, windows, extDoors, intDoors, bearing, extGross, extNet, partitionLen, partitions, innerThick, floorIn, basementIn, usable, flights, bathrooms, roofArea, gutters, complex, wall };
}

// ---------- prices ----------

const priceDir = () => path.join(config.dataDir, 'house-prices');
export const slug = (city) => normalizePlace(city).replace(/[^a-zа-я0-9]+/g, '-').replace(/^-|-$/g, '') || 'city';

/** Цены городов в памяти: папка меняется раз в неделю, а смету считают без остановки. */
let books = { dir: '', changed: 0, list: [] };
export function loadBooks() {
  const dir = priceDir();
  let changed;
  try { changed = fs.statSync(dir).mtimeMs; } catch { return []; }
  if (books.dir !== dir || books.changed !== changed) {
    books = { dir, changed, list: fs.readdirSync(dir).filter((f) => f.endsWith('.json')).flatMap((f) => {
      try { return [JSON.parse(fs.readFileSync(path.join(dir, f), 'utf8'))]; } catch { return []; }
    }) };
  }
  return books.list;
}
/** Когда цены собирали в последний раз и сколько городов (отчёт владельцу, журнал запуска). */
export function pricesStatus() {
  const list = loadBooks();
  return { cities: list.length, updatedAt: list.map((b) => b.updatedAt).filter(Boolean).sort().at(-1) || null };
}
/** Какие цены возьмёт смета для этого города — до расчёта: свои, ближайшего города, средние или ориентир (`cities` меньше двух). */
export function priceSource({ city, region, lat, lon } = {}) {
  const { get: _, ...source } = resolvePrices(String(city || '').slice(0, 60), lat, lon, String(region || '').slice(0, 80));
  return { ...source, updatedAt: source.updatedAt ?? (source.cities > 1 ? pricesStatus().updatedAt : null) };
}

/**
 * Почём сейчас в городе материалы из этого списка — для «Смета сама следит за ценами». Только настоящие предложения самого города
 * или соседнего (до 300 км): ориентир не меняется, и «подешевело» по нему сказать нельзя.
 */
export function materialPrices({ city, region, lat, lon, codes = [] } = {}) {
  const prices = resolvePrices(String(city || '').slice(0, 60), lat, lon, String(region || '').slice(0, 80));
  const items = [...new Set(codes)].slice(0, 60).filter((code) => BY_CODE.get(code)?.kind === 'material').flatMap((code) => {
    const item = BY_CODE.get(code), price = prices.get(code);
    return price.estimated ? [] : [{ code, name: item.name, unit: item.unit, typical: price.typical, low: price.low }];
  });
  return { city: prices.city, updatedAt: prices.updatedAt, items };
}

function distanceKm(a, b) {
  const rad = Math.PI / 180;
  const dLat = (b.lat - a.lat) * rad, dLon = (b.lon - a.lon) * rad;
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(a.lat * rad) * Math.cos(b.lat * rad) * Math.sin(dLon / 2) ** 2;
  return 12_742 * Math.asin(Math.sqrt(h));
}

const median = (xs) => { const s = [...xs].sort((a, b) => a - b); return s.length ? (s.length % 2 ? s[(s.length - 1) / 2] : (s[s.length / 2 - 1] + s[s.length / 2]) / 2) : 0; };

/**
 * Prices for a city: its own weekly book, else the nearest one within 300 km, else the Russian median; per item.
 * The last resort is the base guide (a Moscow level) times the regional coefficient of the city — the same table as
 * in the app, so a house in Voronezh is not priced like one in Moscow.
 */
export function resolvePrices(city, lat, lon, region = '') {
  const factor = regionFactor(city, region);
  const books = loadBooks();
  const own = books.find((b) => normalizePlace(b.city) === normalizePlace(city));
  let near = null;
  if (!own && Number.isFinite(lat) && Number.isFinite(lon)) {
    near = books.filter((b) => Number.isFinite(b.lat) && Number.isFinite(b.lon)).map((b) => ({ b, d: distanceKm({ lat, lon }, b) }))
      .filter((x) => x.d <= 300).sort((x, y) => x.d - y.d)[0] || null;
  }
  const book = own || near?.b || null;
  const russia = (code) => {
    const xs = books.map((b) => b.items?.[code]).filter((x) => x && x.typical > 0);
    return xs.length >= 2 ? { low: median(xs.map((x) => x.low)), typical: median(xs.map((x) => x.typical)), high: median(xs.map((x) => x.high)), sources: [], cities: xs.length } : null;
  };
  return {
    city: book?.city || null, coverage: own ? 'city' : near ? 'nearby' : 'national', distanceKm: near ? Math.round(near.d) : undefined, updatedAt: book?.updatedAt || null, cities: books.length,
    get(code) {
      const item = BY_CODE.get(code);
      const real = book?.items?.[code];
      if (real && real.typical > 0) return { low: real.low || real.typical, typical: real.typical, high: real.high || real.typical, example: real.example || '', sources: (real.sources || []).slice(0, 3), missing: false };
      const ru = russia(code);
      if (ru) return { ...ru, example: '', missing: false, estimated: true, note: `Медиана по ${ru.cities} городам России` };
      const k = item.kind === 'material' ? factor.materials : factor.labor;
      const typical = Math.round(item.base * k);
      const note = k === 1 ? 'Ориентир: реальных предложений по городу ещё нет' : `Ориентир ×${String(k).replace('.', ',')} для региона: реальных предложений по городу ещё нет`;
      return { low: Math.round(typical * 0.85), typical, high: Math.round(typical * 1.2), example: '', sources: [], missing: false, estimated: true, regional: k, note };
    },
  };
}

// ---------- the estimate ----------

/** Lines of the estimate: works with their materials, then machines and delivery trips. */
export function lines(p) {
  const g = geometry(p);
  const { L, W, F, H, Hs, P, S0, wall } = g;
  const works = [];
  const notes = [];
  // `label` — у работы, которая в разделе встречается не раз: «…: пол первого этажа», «…: чердак».
  const W_ = (section, code, quantity, basis, materials = [], label = '') => {
    if (!(quantity > 0)) return;
    // Materials stay fractional per work (priced as used); bags and pieces are rounded up once, in the purchase list.
    works.push({ section, code, label, quantity: r2(quantity), basis, materials: materials.filter((m) => m.quantity > 0).map((m) => ({ ...m, quantity: fine(m.quantity) })) });
  };
  const M = (code, quantity, note = '') => ({ code, unit: BY_CODE.get(code).unit, quantity, note });
  const t = { gravel: 0, steel: 0, wood: 0, blocks: 0, roof: 0, bags: 0, finish: 0 };
  let excavation = 0, backfill = 0, soilOut = 0, pours = 0, crane = 0;
  const digs = [];
  const has = (f) => p.foundations.includes(f);
  const pileKind = has('bored') ? 'bored' : has('piles') ? 'screw' : null;
  const rigid = has('strip') || has('slab') || has('ushp');

  // Подготовительные
  W_('Подготовительные работы', 'w_layout', 1, 'разбивка осей и вынос в натуру');
  W_('Подготовительные работы', 'w_site', 1, 'бытовка, временный щит на период строительства');

  // Фундамент (и цокольный этаж)
  const F_ = 'Фундамент', Z_ = 'Земляные работы';
  const dig_ = (volume, basis) => { excavation += volume; digs.push({ volume, basis }); };
  const pilesUnder = (count, basis) => {
    if (pileKind === 'bored') {
      W_(F_, 'w_bored_pile', count, `буронабивные сваи Ø300 мм, 2,5 м: ${basis}`, [M('concrete', count * 0.18), M('rebar', count * 0.02)]);
      t.steel += count * 0.02; pours += 1;
    } else {
      W_(F_, 'w_piles', count, `винтовые сваи 108 мм: ${basis}`, [M('pile', count)]);
      t.steel += count * 0.03;
    }
  };
  const grid = (step) => up(L / step + 1) * up(W / step + 1);
  if (p.basement.on) {
    const Hb = p.basement.height, depth = r2(Hb / 2), pitA = (L + 2) * (W + 2);
    // Под полом цоколя — плита 0,3, подушка 0,4 и утеплитель 0,1 м.
    const under = r2(0.7 + (p.basement.insulate ? 0.1 : 0)), dig = pitA * (depth + under);
    dig_(dig, `котлован под цокольный этаж ${n(pitA)} м² × ${n(depth + under)} м: пол цоколя на ${n(depth)} м ниже земли, под ним плита и подушка ${n(under)} м`);
    const A = (L + 0.6) * (W + 0.6), conc = A * 0.3 * 1.02;
    backfill = (pitA - A) * under + (pitA - S0) * depth;
    soilOut = dig - backfill;
    const lenB = P + g.bearing, inside = g.bearing ? ' + внутренняя несущая' : '';
    W_(F_, 'w_cushion', A * 0.4, 'подушка: песок 300 мм + щебень 100 мм', [M('sand', A * 0.3 * 1.2), M('gravel', A * 0.1 * 1.2)]);
    if (pileKind) pilesUnder(grid(2), `сетка 2×2 м под плитой цоколя (${n(S0)} м²)`);
    W_(F_, 'w_slab', conc, `плита цокольного этажа ${n(L + 0.6)} × ${n(W + 0.6)} м × 300 мм`,
      [M('concrete', conc), M('rebar', conc * 0.11), M('board', (2 * (L + W + 1.2)) * 0.3 * 0.025), ...(p.basement.insulate ? [M('xps', A)] : [])]);
    t.gravel += A * 0.1 * 1.2 * 1.4; t.steel += conc * 0.11; pours += 1;
    if (p.basement.walls === 'fbs') {
      const rows = up(Hb / 0.6), inRow = up(lenB / 2.4), blocks = rows * inRow, beltB = lenB * 0.4 * 0.25;
      W_(F_, 'w_fbs', blocks, `стены цоколя из ФБС 24.4.6: ${inRow} блоков в ряду × ${rows} рядов${inside ? ` (периметр${inside})` : ''}`, [M('fbs', blocks), M('mortar', blocks * 1.5)]);
      W_(F_, 'w_belt', beltB, 'армопояс по блокам ФБС под перекрытие', [M('concrete', beltB), M('rebar', beltB * 0.1)]);
      t.blocks += blocks * 1.3; t.bags += blocks * 1.5 * 0.025; t.steel += beltB * 0.1; crane += Math.max(1, blocks / 45);
    } else {
      const vol = lenB * Hb * 0.3 * 1.03;
      W_(F_, 'w_basement_walls', vol, `монолитные стены цоколя 300 мм: ${n(lenB)} м (периметр${inside}) × высота ${n(Hb)} м`,
        [M('concrete', vol), M('rebar', vol * 0.09), M('board', lenB * Hb * 2 * 0.025 * 0.5, 'опалубка, оборачиваемость 2')]);
      t.steel += vol * 0.09; t.wood += lenB * Hb * 2 * 0.025 * 0.5 * 0.55; pours += 1;
    }
    W_(F_, 'w_waterproof', P * Hb + A, 'гидроизоляция стен цоколя снаружи и под плитой', [M('waterproof', (P * Hb + A) * 1.15)]);
    if (p.basement.insulate) W_(F_, 'w_insulate_base', P * Hb, 'утепление стен цоколя XPS 100 мм снаружи', [M('xps', P * Hb * 1.05)]);
    W_(F_, 'w_drainage', P + 8, 'пристенный дренаж по периметру с колодцами', [M('drain_pipe', P + 8), M('geotextile', (P + 8) * 2), M('gravel', (P + 8) * 0.3)]);
    t.gravel += (P + 8) * 0.3 * 1.4;
    if (rigid || has('columns')) notes.push('С цокольным этажом отдельные лента, плита или столбы не нужны — фундамент это плита и стены цоколя.');
  } else {
    if (has('strip')) {
      const len = P + g.bearing, h = pileKind ? 0.7 : 1.5, b = 0.4, depth = pileKind ? 0.8 : 1.3;
      const conc = len * b * h * 1.02;
      dig_(len * 0.8 * depth, `траншея ${n(len)} м.п. × 0,8 × ${n(depth)} м`);
      W_(F_, 'w_cushion', len * 0.8 * 0.2, 'подушка 200 мм под ленту', [M('sand', len * 0.8 * 0.2 * 1.2)], has('slab') ? 'под лентой' : '');
      if (pileKind) pilesUnder(up(len / 2), `под лентой с шагом 2 м — свайно‑ростверковый (${n(len)} м.п.)`);
      W_(F_, 'w_strip', conc, `${pileKind ? 'лента‑ростверк' : 'лента'} ${n(len)} м.п. × ${n(b)} × ${n(h)} м (периметр ${n(P)} м${g.bearing ? ' + внутренняя несущая' : ''})`,
        [M('concrete', conc), M('rebar', conc * 0.08), M('board', 2 * len * h * 0.025 * 0.5, 'опалубка, оборачиваемость 2')]);
      W_(F_, 'w_waterproof', len * (h + b), 'боковая и горизонтальная гидроизоляция ленты', [M('waterproof', len * (h + b) * 1.15)], has('slab') ? 'лента' : '');
      t.steel += conc * 0.08; t.wood += 2 * len * h * 0.025 * 0.5 * 0.55; pours += 1;
      if (!has('slab')) {
        const A = g.floorIn, floorConc = A * 0.1;
        W_(F_, 'w_floor', floorConc, `бетонный пол по грунту 100 мм между стенами, ${n(A)} м²`, [M('concrete', floorConc), M('rebar', A * 0.005), M('sand', A * 0.2 * 1.2), M('xps', A)]);
        t.steel += A * 0.005; pours += 1;
      }
    }
    if (has('slab')) {
      const inside = has('strip'); // плита в обвязке ленты вместо пола по грунту
      const A = inside ? S0 : (L + 0.6) * (W + 0.6), th = inside ? 0.2 : pileKind ? 0.25 : 0.3, conc = A * th * 1.02;
      if (!inside) dig_(A * 0.5, `котлован под плиту ${n(A)} м² × 0,5 м`);
      W_(F_, 'w_cushion', A * 0.4, 'подушка: песок 300 мм + щебень 100 мм', [M('sand', A * 0.3 * 1.2), M('gravel', A * 0.1 * 1.2)], inside ? 'под плитой' : '');
      if (pileKind && !inside) pilesUnder(grid(2), `сетка 2×2 м под плитой — свайно‑плитный (${n(S0)} м²)`);
      W_(F_, 'w_slab', conc, inside ? `плита ${n(S0)} м² × 200 мм в обвязке ленты` : `плита ${n(L + 0.6)} × ${n(W + 0.6)} м × ${Math.round(th * 1000)} мм`,
        [M('concrete', conc), M('rebar', conc * 0.11), M('xps', A), ...(inside ? [] : [M('board', (2 * (L + W + 1.2)) * th * 0.025)])]);
      W_(F_, 'w_waterproof', A, 'гидроизоляция под плиту', [M('waterproof', A * 1.15)], inside ? 'под плитой' : '');
      t.gravel += A * 0.1 * 1.2 * 1.4; t.steel += conc * 0.11; pours += 1;
    }
    if (has('ushp')) {
      const A = (L + 0.6) * (W + 0.6), conc = A * 0.1 + P * 0.25 * 0.35;
      dig_(A * 0.4, `котлован под УШП ${n(A)} м² × 0,4 м`);
      W_(F_, 'w_cushion', A * 0.4, 'подушка: щебень 200 мм + песок 200 мм', [M('sand', A * 0.2 * 1.2), M('gravel', A * 0.2 * 1.2)]);
      if (pileKind) pilesUnder(grid(2.5), 'сетка 2,5×2,5 м под УШП — для слабых и пучинистых грунтов');
      W_(F_, 'w_ushp', A, `УШП ${n(A)} м²: XPS 200 мм, плита 100 мм с рёбрами по периметру, тёплый пол и коммуникации в плите`,
        [M('concrete', conc), M('rebar', conc * 0.1), M('xps', A * 2 + P * 0.6 * 2)]);
      W_(F_, 'w_drainage', P + 4, 'дренаж по периметру УШП', [M('drain_pipe', P + 4), M('geotextile', (P + 4) * 2)]);
      t.gravel += A * 0.2 * 1.2 * 1.4; t.steel += conc * 0.1; pours += 1;
    }
    if (pileKind && !rigid) {
      const count = up(P / 2) + up(g.bearing / 2.5) + up(S0 / 9);
      pilesUnder(count, `шаг 2 м по периметру и несущей + поле под пол (${n(S0)} м²)`);
      if (pileKind === 'bored') {
        const len = P + g.bearing, vol = len * 0.4 * 0.5;
        W_(F_, 'w_grillage_mono', vol, `монолитный ростверк 400×500 мм по сваям: ${n(len)} м.п.`, [M('concrete', vol), M('rebar', vol * 0.1), M('board', len * 0.5 * 2 * 0.025)]);
        W_(F_, 'w_grillage', W * up(L / 3), 'лаги пола по ростверку', [M('lumber', W * up(L / 3) * 0.15 * 0.2 * 1.1)]);
        t.steel += vol * 0.1; t.wood += W * up(L / 3) * 0.15 * 0.2 * 0.5; pours += 1;
      } else {
        const gr = P + g.bearing + W * up(L / 3);
        W_(F_, 'w_grillage', gr, 'обвязка брусом 150×200 по сваям и лагам', [M('lumber', gr * 0.15 * 0.2 * 1.1)]);
        t.wood += gr * 0.15 * 0.2 * 0.5;
      }
    }
    if (has('columns') && !pileKind && !rigid) {
      const count = up(P / 2) + up(g.bearing / 2.5) + up(S0 / 9), gr = P + g.bearing + W * up(L / 3);
      excavation += count * 0.6 * 0.6 * 1.6;
      W_(F_, 'w_columns', count, `столбчатый фундамент: ${count} опор 400×400 мм на 1,5 м`, [M('concrete', count * 0.24), M('rebar', count * 0.012)]);
      W_(F_, 'w_grillage', gr, 'обвязка брусом 150×200 по опорам и лагам', [M('lumber', gr * 0.15 * 0.2 * 1.1)]);
      t.steel += count * 0.012; t.wood += gr * 0.15 * 0.2 * 0.5; pours += 1;
    }
  }

  // До 50 м³ экскаватор едет на полную смену — по метрам такой объём не берут.
  if (excavation > 0 && excavation < 50 && digs.length) W_(Z_, 'w_dig_shift', 1, digs.map((d) => d.basis).join('; ') + `: ${n(excavation)} м³ — работа на одну смену`);
  else digs.forEach((d) => W_(Z_, 'w_dig', d.volume, d.basis));
  W_(Z_, 'w_backfill', backfill, `грунт обратно вокруг стен цоколя после гидроизоляции; остальные ${n(soilOut)} м³ — на вывоз`);
  if (p.finish !== 'shell' && (p.basement.on || rigid || pileKind === 'bored')) {
    const A = P + 4;
    W_(F_, 'w_blind_area', A, `отмостка вокруг дома шириной 1 м: ${n(A)} м², бетон 100 мм с сеткой по песку`, [M('concrete', A * 0.1 * 1.02), M('rebar', A * 0.003), M('sand', A * 0.1 * 1.2)]);
    t.steel += A * 0.003;
  }

  // Стены и перегородки
  const S_ = 'Стены и перегородки';
  const inner = g.bearing * H;
  const MASONRY = {
    gasblock: { work: 'w_gasblock', mat: [['gasblock', 1]], bind: ['glue', 1.1], tons: 0.55 },
    foam: { work: 'w_foam', mat: [['foamblock', 1]], bind: ['glue', 1.2], tons: 0.6 },
    polystyrene: { work: 'w_foam', mat: [['psb_block', 1]], bind: ['glue', 1.1], tons: 0.5 },
    keramzit: { work: 'w_keramzit', mat: [['keramzit_block', 1]], bind: ['mortar', 12], tons: 1.1 },
    arbolit: { work: 'w_arbolit', mat: [['arbolit', 1]], bind: ['mortar', 8], tons: 0.7 },
    brick: { work: 'w_brick', mat: [['brick', 394]], bind: ['mortar', 17], tons: 1.8 },
    ceramic: { work: 'w_ceramic', mat: [['ceramic', 1]], bind: ['mortar', 7], tons: 0.8 },
  };
  const mas = MASONRY[p.walls];
  const mm = Math.round(wall.thick * 1000);
  if (mas) {
    const vol = (g.extNet * wall.thick + inner * g.innerThick) * 1.04;
    W_(S_, mas.work, vol, `${wall.title} ${mm} мм: наружные ${n(g.extNet)} м² за вычетом окон и дверей × ${n(wall.thick)} м${inner ? ` + несущая ${n(inner)} м²` : ''}${g.gables ? (p.roof === 'flat' ? ' (с парапетом)' : ' (с фронтонами)') : ''}`,
      [...mas.mat.map(([code, k]) => M(code, vol * k)), M(mas.bind[0], vol * mas.bind[1])]);
    t.blocks += vol * mas.tons; t.bags += vol * mas.bind[1] * 0.025;
  } else if (p.walls === 'icf') {
    const a = g.extNet + inner;
    W_(S_, 'w_icf', a, `стены в несъёмной опалубке ${n(a)} м²: блоки ${mm} мм, бетонное ядро 150 мм`, [M('icf_block', a * 1.03), M('concrete', a * 0.15 * 1.02), M('rebar', a * 0.15 * 0.08)]);
    t.steel += a * 0.15 * 0.08; pours += F;
  } else if (p.walls === 'sip') {
    const a = g.extNet + inner;
    W_(S_, 'w_sip', a, `стены из СИП‑панелей ${mm} мм: ${n(a)} м²`, [M('sip_panel', a * 1.05), M('lumber', a * 0.012), M('membrane', a * 1.1)]);
    t.wood += a * 0.012 * 0.5 + a * 0.022;
  } else if (p.walls === 'frame') {
    const a = g.extNet + inner;
    W_(S_, 'w_frame', a, `каркасные стены ${n(a)} м²: стойки 50×${mm === 150 ? 150 : 200}, утеплитель ${mm} мм, OSB снаружи`,
      [M('lumber', a * 0.045), M('wool', a * mm / 100), M('osb', a * 1.1), M('membrane', a * 2.2)]);
    t.wood += a * 0.045 * 0.5 + a * 1.1 * 0.008;
  } else if (p.walls === 'log') {
    const a = g.extNet + inner, vol = a * wall.thick * 1.12;
    W_(S_, 'w_log', vol, `сруб из оцилиндрованного бревна Ø${mm} мм: ${n(a)} м² стен`, [M('log', vol), M('jute', a / 0.2)]);
    t.wood += vol * 0.55;
  } else {
    const a = g.extNet + inner, vol = a * wall.thick * 1.1;
    W_(S_, 'w_timber', vol, `стены из бруса ${mm} мм: ${n(a)} м²`, [M('timber', vol), M('wool', a * 0.1)]);
    t.wood += vol * 0.5;
  }
  if (wall.heavy && p.walls !== 'icf') {
    const belts = Hs.reduce((n, h) => n + (h > 4 ? 2 : 1), 0);
    const belt = P * 0.4 * 0.25 * belts;
    W_(S_, 'w_belt', belt, `армопояс по периметру: ${belts} шт.${Hs.some((h) => h > 4) ? ' (на этажах выше 4 м — два)' : ' (на каждом этаже)'} × ${n(P)} м × 0,4 × 0,25`, [M('concrete', belt), M('rebar', belt * 0.1)]);
    t.steel += belt * 0.1;
  }
  if (wall.heavy) {
    // Перемычки: окно 1,5 м и двери — с опиранием в обе стороны; в наружной стене — в несколько рядов по толщине.
    const open = mas ? ((g.above + g.attic) * 0.14 / 2.7) * 1.9 + g.extDoors * 1.3 : 0, doors = g.intDoors * 1.3;
    const lintels = open * Math.max(1, Math.floor(wall.thick / 0.12)) + doors;
    W_(S_, 'w_lintel', open + doors, `перемычки над ${open ? 'окнами и дверями' : 'дверями'}: ${n(open + doors)} м.п. проёмов с опиранием`, [M('lintel', lintels)]);
    t.blocks += lintels * 0.04;
    const partVol = g.partitions * 0.1 * 1.05;
    W_(S_, 'w_partition', g.partitions, `перегородки из газобетона 100 мм: ≈${n(g.partitionLen)} м.п. на этаж`, [M('gasblock', partVol), M('glue', partVol * 1.1)]);
    t.blocks += partVol * 0.55;
    if (p.sound.partitions) {
      W_(S_, 'w_sound_partitions', g.partitions, 'шумоизоляция перегородок с одной стороны: каркас, акустическая вата 50 мм, гипсокартон', [M('acoustic_wool', g.partitions * 1.05), M('gkl', g.partitions * 1.05)]);
      t.finish += g.partitions * 0.012;
    }
  } else {
    W_(S_, 'w_partition', g.partitions, p.sound.partitions ? 'каркасные перегородки с шумоизоляцией: акустическая вата 100 мм (2 × 50)' : 'каркасные перегородки',
      [M('lumber', g.partitions * 0.02), p.sound.partitions ? M('acoustic_wool', g.partitions * 2) : M('wool', g.partitions)]);
    t.wood += g.partitions * 0.02 * 0.5;
  }

  // Перекрытия
  const O_ = 'Перекрытия';
  // Дом на сваях или столбах без ленты и плиты: пол первого этажа — утеплённый, по лагам.
  if (!p.basement.on && !rigid) {
    W_(O_, 'w_beams', S0, `пол первого этажа ${n(S0)} м²: лаги 50×200 мм по обвязке, утепление 200 мм, черновой пол`,
      [M('lumber', S0 * 0.02), M('wool', S0 * 2), M('osb', S0 * 1.05), M('membrane', S0 * 2.2)], 'пол первого этажа');
    t.wood += S0 * 0.02 * 0.5 + S0 * 1.05 * 0.008;
  }
  // Над цоколем — выбранное перекрытие; между этажами бетон держат только тяжёлые стены, на лёгких — балки.
  const floorKind = wall.heavy ? p.slabs : 'wood';
  const spans = [
    { where: 'над цоколем', area: g.basement, kind: p.slabs, levels: 1 },
    { where: 'между этажами', area: S0 * (F - 1), kind: floorKind, levels: F - 1 },
  ].filter((s) => s.area > 0);
  for (const { where, area, kind, levels } of spans) {
    if (kind === 'monolith') {
      const c = area * 0.2;
      W_(O_, 'w_monolith', c, `монолит 200 мм ${where}, ${n(area)} м²`, [M('concrete', c), M('rebar', c * 0.12)], where);
      t.steel += c * 0.12; pours += levels;
    } else if (kind === 'hollow') {
      W_(O_, 'w_hollowcore', area, `пустотные плиты ПК ${where}, ${n(area)} м² — монтаж краном`, [M('hollowcore', area * 1.02)], where);
      t.blocks += area * 0.32;
    } else {
      W_(O_, 'w_beams', area, `по деревянным балкам ${where}, ${n(area)} м²`, [M('lumber', area * 0.06), M('wool', area), M('osb', area * 1.05)], where);
      t.wood += area * 0.06 * 0.5;
      if (where === 'над цоколем') notes.push('Над цоколем надёжнее монолит или пустотные плиты: дерево над подвалом — только с вентиляцией и антисептиком.');
    }
    if (p.sound.slabs) W_(O_, 'w_sound_floor', area, `шумоизоляция перекрытий — «плавающий пол»: ${n(area)} м²`, [M('acoustic_mat', area * 1.1)], where);
  }
  const hollowArea = spans.filter((s) => s.kind === 'hollow').reduce((sum, s) => sum + s.area, 0);
  if (hollowArea) crane += Math.max(1, hollowArea / 150);
  if (p.roof !== 'flat') {
    W_(O_, 'w_beams', S0, `${g.attic ? 'пол мансардного этажа' : 'чердачное перекрытие'} по балкам, ${n(S0)} м²`, [M('lumber', S0 * 0.05), M('membrane', S0 * 1.1), ...(g.attic ? [M('osb', S0 * 1.05)] : [])], g.attic ? 'пол мансарды' : 'чердак');
    t.wood += S0 * 0.05 * 0.5;
    if (p.roofInsulation === 'attic' && !g.attic) W_(O_, 'w_attic', S0, 'утепление чердачного перекрытия 200 мм', [M('wool', S0 * 2)]);
    if (p.sound.slabs && g.attic) W_(O_, 'w_sound_floor', S0, 'шумоизоляция пола мансарды', [M('acoustic_mat', S0 * 1.1)], 'пол мансарды');
  } else if (!wall.heavy) {
    W_(O_, 'w_beams', S0, `балки и настил под плоскую кровлю, ${n(S0)} м²`, [M('lumber', S0 * 0.06), M('osb', S0 * 1.05), M('membrane', S0 * 1.1)], 'под крышей');
    t.wood += S0 * 0.06 * 0.5 + S0 * 1.05 * 0.008;
  } else {
    const c = S0 * 0.2;
    W_(O_, 'w_monolith', c, `плита покрытия 200 мм под плоскую кровлю, ${n(S0)} м²`, [M('concrete', c), M('rebar', c * 0.12)], 'под крышей');
    t.steel += c * 0.12; pours += 1;
  }
  if (g.flights) {
    const basis = `подъёмов на этаж: ${g.flights}`;
    if (p.finish === 'turnkey') { W_(O_, 'w_stair', g.flights, `${basis}; готовая, с перилами`, [M('stair', g.flights)]); t.wood += g.flights * 0.3; }
    else if (wall.heavy) { W_(O_, 'w_stair_mono', g.flights, `${basis}; бетонная, без отделки и перил`, [M('concrete', g.flights * 1.3), M('rebar', g.flights * 0.12)]); t.steel += g.flights * 0.12; }
    else { W_(O_, 'w_stair_wood', g.flights, `${basis}; черновая из доски, без перил`, [M('lumber', g.flights * 0.4)]); t.wood += g.flights * 0.2; }
  }

  // Кровля
  const K_ = 'Кровля';
  if (p.roof === 'flat') {
    const pvc = p.roofCover === 'pvc';
    W_(K_, 'w_flatroof', g.roofArea, `плоская кровля ${n(g.roofArea)} м² с парапетом: XPS 200 мм, разуклонка, ${pvc ? 'ПВХ‑мембрана' : '2 слоя наплавляемой мембраны'}`,
      [M('xps', S0 * 2), pvc ? M('pvc_membrane', g.roofArea * 1.12) : M('waterproof', g.roofArea * 2.3)]);
    const drains = Math.max(2, up(S0 / 100));
    W_(K_, 'w_flat_drain', drains, `водосток: воронка на ≈100 м² кровли, не меньше двух — ${drains} шт. с трубой до земли`, [M('flat_drain', drains)]);
    W_(K_, 'w_parapet_cap', P, `металлические крышки на парапет по периметру: ${n(P)} м`, [M('parapet_cap', P * 1.05)]);
  } else {
    const heavyCover = p.roofCover === 'ceramic' || p.roofCover === 'cement';
    const waste = g.complex ? 1.15 : 1.1, code = COVER_CODE[p.roofCover];
    W_(K_, 'w_rafters', g.roofArea, `${LABEL.roof[p.roof]}, уклон ${p.pitch}°, со свесами 0,5 м: ${n(g.roofArea)} м² по скатам${heavyCover ? ', стропила усилены под тяжёлую черепицу' : ''}`,
      [M('lumber', g.roofArea * (heavyCover ? 0.05 : 0.04)), M('membrane', g.roofArea * 1.15)]);
    const cover = [M(code, g.roofArea * waste)];
    if (p.roofCover === 'softroof') cover.push(M('osb', g.roofArea * 1.05));
    W_(K_, 'w_roofing', g.roofArea, `${LABEL.roofCover[p.roofCover]}, запас ${Math.round((waste - 1) * 100)} % на подрезку${g.complex ? ' — сложная крыша: ендовы, хребты' : ''}`, cover);
    W_(K_, 'w_gutter', g.gutters, p.roof === 'shed' ? 'желоб по нижнему свесу, водосточные трубы' : 'желоба по свесам, водосточные трубы по углам', [M('gutter', g.gutters)]);
    if (p.roofInsulation === 'roof' || g.attic) {
      W_(K_, 'w_roof_insulation', g.roofArea, `утепление по стропилам 200 мм с пароизоляцией — ${g.attic ? 'жилая мансарда' : 'утеплённая кровля'}`, [M('wool', g.roofArea * 2), M('membrane', g.roofArea * 1.1)]);
    }
    t.wood += g.roofArea * (heavyCover ? 0.05 : 0.04) * 0.5 + (p.roofCover === 'softroof' ? g.roofArea * 0.008 : 0);
    t.roof += g.roofArea * waste * (BY_CODE.get(code).t || 0.005);
  }

  // Окна и двери
  const D_ = 'Окна и двери';
  W_(D_, 'w_window', g.windows, `остекление ≈14 % площади жилых этажей (норма естественного света)${g.basement ? ' + окна цоколя' : ''}: ${n(g.windows)} м²`, [M('window', g.windows)]);
  W_(D_, 'w_door_ext', g.extDoors, g.extDoors > 1 ? 'главный вход и выход на участок' : 'главный вход', [M('door_ext', g.extDoors)]);
  if (p.finish === 'turnkey') W_(D_, 'w_door_int', g.intDoors, '≈1 дверь на 14 м² дома', [M('door_int', g.intDoors)]);

  // Фасад: утепление и отделка — мокрый фасад, вентфасад или облицовка
  const FA = 'Фасад';
  const fa = g.extNet;
  let ins = p.facadeInsulation.material;
  const th = p.facadeInsulation.thickness;
  if (VENT.has(p.facade) && ins === 'eps') { ins = 'wool'; notes.push('В вентфасаде — только негорючая минвата: пенопласт заменён на минвату той же толщины.'); }
  const woodWalls = p.walls === 'timber' || p.walls === 'log';
  const insCode = ins === 'wool' ? 'facade_wool' : 'eps_facade';
  const insQty = fa * (th / 100) * 1.05;
  const insText = ins === 'wool' ? `минвата ${th} мм` : `пенопласт ПСБ‑С 25Ф ${th} мм`;
  if (woodWalls && WET.has(p.facade)) notes.push('Брус и бревно по фасаду не штукатурят и не красят фасадной краской — подойдут планкен, сайдинг или фиброцемент.');
  const wetOk = WET.has(p.facade) && !woodWalls;
  if (ins !== 'none' && (wetOk || p.facade === 'none')) {
    W_(FA, 'w_facade_insulation', fa, `утепление фасада — «мокрый фасад»: ${insText}, ${n(fa)} м²`, [M(insCode, insQty), M('wet_facade_kit', fa * 1.05)]);
    if (p.facade === 'none') notes.push('Утеплитель на фасаде нужно закрыть отделкой — без неё он разрушается от солнца и влаги.');
  }
  if (wetOk && (p.facade === 'bark' || p.facade === 'stone')) W_(FA, 'w_facade_plaster', fa, `${LABEL.facade[p.facade]}: ${n(fa)} м²${ins !== 'none' ? ' по утеплителю' : ''}`, [M(p.facade === 'bark' ? 'facade_plaster' : 'stone_plaster', fa * 1.05)]);
  if (wetOk && p.facade === 'paint') W_(FA, 'w_facade_paint', fa, `фасадная покраска: ${n(fa)} м²`, [M('facade_paint', fa * 1.05)]);
  if (wetOk && p.facade === 'clinker') { W_(FA, 'w_clinker', fa, `клинкерная плитка: ${n(fa)} м²${ins !== 'none' ? ' по утеплителю' : ''}`, [M('clinker', fa * 1.06)]); t.blocks += fa * 0.02; }
  if (p.facade === 'facing') {
    const mats = [M('facing_brick', fa * 51), M('mortar', fa * 2.1), M('flex_ties', fa * 5), ...(ins !== 'none' ? [M(insCode, insQty)] : [])];
    W_(FA, 'w_facing', fa, `облицовка в полкирпича ${n(fa)} м²${ins !== 'none' ? ` с утеплителем в зазоре (${insText})` : ''}`, mats);
    t.blocks += fa * 51 * 0.0025; t.bags += fa * 2.1 * 0.025;
  }
  if (p.facade === 'siding' || p.facade === 'planken') {
    // Обрешётка для сайдинга уже в его цене.
    const mats = [M(p.facade, fa * 1.08), ...(p.facade === 'planken' ? [M('subframe_wood', fa)] : []), M('membrane', fa * 1.1), ...(ins !== 'none' ? [M('facade_wool', insQty)] : [])];
    W_(FA, ins !== 'none' ? 'w_vent_facade' : p.facade === 'siding' ? 'w_siding' : 'w_planken', fa, `${LABEL.facade[p.facade]} по обрешётке: ${n(fa)} м²${ins !== 'none' ? ` + утепление (${insText}) и ветрозащита` : ''}`, mats);
    t.wood += fa * 0.004;
  }
  if (['metal_siding', 'fibrocement', 'porcelain'].includes(p.facade)) {
    const code = { metal_siding: 'metal_siding', fibrocement: 'fibrocement', porcelain: 'porcelain_facade' }[p.facade];
    const mats = [M(code, fa * 1.06), M('subframe_metal', fa), M('membrane', fa * 1.1), ...(ins !== 'none' ? [M('facade_wool', insQty)] : [])];
    W_(FA, 'w_vent_facade', fa, `вентфасад: ${LABEL.facade[p.facade]}, ${n(fa)} м²${ins !== 'none' ? ` + утепление (${insText})` : ''}`, mats);
    t.blocks += fa * (BY_CODE.get(code).t || 0.01);
  }
  if (p.basement.on) {
    const bandH = r2(Math.max(0.3, p.basement.height / 2)), band = P * bandH;
    W_(FA, 'w_clinker', band, `отделка надземной части цоколя клинкерной плиткой: ${n(P)} м × ${n(bandH)} м`, [M('clinker', band * 1.06)], p.facade === 'clinker' ? 'цоколь' : '');
    t.blocks += band * 0.02;
  }

  // Инженерные системы
  const E_ = 'Инженерные системы', e = p.engineering;
  const area = g.area;
  if (e.electric) W_(E_, 'w_electric', area, `электрика на ${n(area)} м²: щит, кабель, розетки, свет`, [M('electric_mat', area)]);
  const points = g.bathrooms * 4 + 2;
  if (e.water) W_(E_, 'w_plumb', points, `${g.bathrooms} с/у × 4 точки + кухня 2 точки`, [M('plumb_mat', points)]);
  if (e.heating !== 'none') {
    // УШП греет первый этаж сама: радиаторы — только выше.
    const warmSlab = !p.basement.on && has('ushp'), rads = up((area - (warmSlab ? S0 : 0)) / 12);
    W_(E_, 'w_heating', rads, `радиатор на ≈12 м²${warmSlab ? ' на этажах выше первого, первый греет плита' : ''}: ${rads} шт.`, [M('radiator', rads)]);
    W_(E_, 'w_boiler', 1, e.heating === 'gas' ? 'газовый котёл (без подключения к газу — ТУ отдельно)' : 'электрокотёл', [M(e.heating === 'gas' ? 'boiler' : 'eboiler', 1)]);
  }
  if (e.heating === 'gas') W_(E_, 'w_chimney', 1, 'дымоход котла через стену или крышу', [M('chimney', 1)]);
  if (p.finish !== 'shell') W_(E_, 'w_vent', g.bathrooms + 1, g.bathrooms ? `вытяжка: санузлы (${g.bathrooms}) и кухня` : 'вытяжка кухни', [M('vent_duct', g.bathrooms + 1)]);
  if (e.sewer === 'septic') W_(E_, 'w_septic', 1, 'автономная канализация', [M('septic', 1)]);
  if (e.well) W_(E_, 'w_well', 40, 'скважина ≈40 м (глубина уточняется по участку)', [M('pump', 1)]);

  // Внутренняя отделка
  const I_ = 'Внутренняя отделка';
  if (p.finish !== 'shell') {
    // Штукатурка «по маякам» — по кладке и монолиту; каркас, СИП, брус и бревно не штукатурят. Стены цоколя — бетон, штукатурятся.
    const basementWalls = g.basement ? (P + g.bearing * 2) * p.basement.height : 0;
    // Наружные стены изнутри: фронтоны — только у жилой мансарды; её скаты зашивают гипсокартоном в любом доме.
    const outer = g.extNet - (g.attic ? 0 : g.gables), slopes = g.attic ? 2 * L * 2.6 : 0;
    const plaster = (wall.heavy ? outer + inner * 2 + g.partitions * 2 : 0) + basementWalls;
    if (plaster > 0) { W_(I_, 'w_plaster', plaster, `штукатурка стен по маякам${g.basement ? ' (включая стены цоколя)' : ''}`, [M('gypsum', plaster * 10 / 30)]); t.bags += plaster * 10 / 1000; }
    const gkl = (wall.heavy ? 0 : g.partitions * 2 + (woodWalls ? 0 : outer + inner * 2)) + slopes;
    if (gkl > 0) {
      W_(I_, 'w_gkl', gkl, `гипсокартон на ${[!wall.heavy && !woodWalls && 'стены', !wall.heavy && 'перегородки', slopes && 'скаты мансарды'].filter(Boolean).join(', ')}: ${n(gkl)} м²`, [M('gkl', gkl * 1.05)]);
      t.finish += gkl * 1.05 * 0.012;
    }
    // Стяжка — только по бетону: пол на ленте или плите, плита цоколя, монолит и пустотные плиты. УШП — уже чистовая плита.
    const ground = g.basement || has('strip') || has('slab') ? (g.basement ? g.basementIn : g.floorIn) : 0;
    const screed = ground + (g.basement && p.slabs !== 'wood' ? g.floorIn : 0) + (floorKind !== 'wood' ? g.floorIn * (F - 1) : 0);
    if (screed > 0) { W_(I_, 'w_screed', screed, `стяжка 50 мм: ${n(screed)} м²`, [M('screed_mix', screed * 2.5)]); t.bags += screed * 2.5 * 0.04; }
    if (p.finish === 'turnkey') {
      const tileFloor = g.bathrooms * 6, tileWalls = g.bathrooms * 20 + 3, rooms = Math.max(g.usable - tileFloor, 0);
      W_(I_, 'w_tile', tileFloor + tileWalls, `с/у: пол ${tileFloor} м² + стены ${tileWalls} м² (с фартуком кухни)`, [M('tile', (tileFloor + tileWalls) * 1.1)]);
      const wet = g.bathrooms * 10;
      W_(I_, 'w_wet', wet, `под плиткой в с/у: пол 6 м² с заводом на стены и зона душа, ${wet} м²`, [M('wet_coat', wet)]);
      W_(I_, 'w_sanitary', g.bathrooms, `по комплекту на санузел: ${g.bathrooms} с/у`, [M('sanitary', g.bathrooms)]);
      W_(I_, 'w_laminate', rooms, `ламинат в комнатах: пол внутри стен ${n(g.usable)} м² без санузлов`, [M('laminate', rooms * 1.07)]);
      const paint = Math.max(plaster + gkl - tileWalls, 0);
      W_(I_, 'w_paint', paint, 'грунтование, шпаклёвка и покраска стен', [M('paint_set', paint)]);
      if (woodWalls) W_(I_, 'w_wood_finish', outer + inner * 2, `стены из ${p.walls === 'log' ? 'бревна' : 'бруса'} изнутри: шлифовка и масло в 2 слоя`, [M('wood_oil', outer + inner * 2)]);
      W_(I_, 'w_ceiling', g.usable, 'натяжные потолки внутри стен', []);
      t.finish += (tileFloor + tileWalls) * 0.025 + rooms * 0.009 + g.bathrooms * 0.12;
    }
  }
  if (Hs.some((h) => h > 4)) notes.push(`Этаж выше 4 м (${Hs.map((h) => String(h).replace('.', ',')).join(' / ')} м): заложен второй армопояс; для высоких стен нужен расчёт конструктора — возможно, пилоны или ригели.`);

  // Техника и доставка — as they are really hired: shifts, outings, trips.
  const logistics = [];
  const L_ = (code, quantity, basis) => { if (quantity > 0) logistics.push({ code, quantity: up(quantity), basis }); };
  if (excavation > 0 && !digs.length) L_('m_excavator', Math.max(1, excavation / 250), `${n(excavation)} м³ грунта, ≈250 м³ за смену`);
  L_('m_pump', pours, `${pours} заливк${pours === 1 ? 'а' : 'и'}: фундамент${pours > 1 ? ', стены и плиты' : ''}`);
  if (crane > 0) L_('m_crane', crane, `${g.basement && p.basement.walls === 'fbs' ? 'блоки ФБС' : ''}${g.basement && p.basement.walls === 'fbs' && hollowArea ? ' и ' : ''}${hollowArea ? 'пустотные плиты' : ''}`);
  const facadeArea = works.filter((w) => w.section === FA && w.code !== 'w_clinker').reduce((s, w) => Math.max(s, w.quantity), 0);
  if (facadeArea > 0 && H > 3.2) L_('m_scaffold', facadeArea * 2, `леса на ${n(facadeArea)} м² фасада на 2 месяца`);
  L_('d_dump', t.gravel / 20, `${n(t.gravel)} т щебня; доставка песка уже в его цене`);
  L_('d_soil', (soilOut * 1.7) / 20, `${n(soilOut)} м³ лишнего грунта из котлована`);
  L_('d_trash', (area * (p.finish === 'shell' ? 0.06 : 0.12)) / 8, `строительный мусор: ≈${n(area * (p.finish === 'shell' ? 0.06 : 0.12))} м³`);
  L_('d_long', (t.steel + t.wood) / 10, `${n(t.steel)} т арматуры и металла, ${n(t.wood)} т пиломатериала`);
  const pallets = t.blocks + t.roof + (t.bags > 3 ? t.bags : 0);
  L_('d_manip', pallets / 10, `${n(pallets)} т на поддонах: блоки/кирпич${t.roof ? ', кровля' : ''}${t.bags > 3 ? ', смеси в мешках' : ''}`);
  const van = t.finish + (t.bags > 3 ? 0 : t.bags);
  L_('d_van', van > 0.05 ? Math.max(1, van / 1.5) : 0, 'отделочные материалы и мелочь');
  if (digs.length && !g.basement) notes.push('Грунт из траншей и котлована остаётся на участке: его вывоза в смете нет.');
  return { geometry: g, works, logistics, notes };
}

const SECTION_ORDER = ['Подготовительные работы', 'Земляные работы', 'Фундамент', 'Стены и перегородки', 'Перекрытия', 'Кровля', 'Окна и двери', 'Фасад', 'Инженерные системы', 'Внутренняя отделка'];

export function estimate(body, { lat, lon } = {}) {
  const p = cleanParams(body);
  // Тяжёлым стенам нужно жёсткое основание: лента, плита, УШП, цоколь или буронабивные сваи с ростверком.
  const rigid = p.basement.on || p.foundations.some((f) => ['strip', 'slab', 'ushp', 'bored'].includes(f));
  if (WALL[p.walls].heavy && !rigid) {
    throw new ApiError(400, 'Винтовые сваи и столбы не держат тяжёлые стены (газобетон, пеноблок, керамзитоблок, кирпич, керамоблок, арболит, монолит). Добавьте плиту или ленту — например «сваи + плита», — выберите буронабивные сваи с ростверком или лёгкие стены: каркас, СИП, брус, бревно.');
  }
  const { geometry: g, works, logistics, notes } = lines(p);
  const levels = `${p.floors} эт.${g.basement ? ' + цоколь' : ''}${g.attic ? ' + мансарда' : ''}`;
  const title = p.title || `Дом ${n(g.L)}×${n(g.W)} м, ${levels}, ${n(g.area)} м²`;
  const ins = p.facadeInsulation.material === 'none' ? '' : `, утепление — ${p.facadeInsulation.material === 'wool' ? 'минвата' : 'пенопласт'} ${p.facadeInsulation.thickness} мм`;
  const heights = `высота этажей ${g.Hs.map((h) => String(h).replace('.', ',')).join(' / ')} м${g.basement ? `, цоколь ${String(p.basement.height).replace('.', ',')} м` : ''}`;
  const result = build({
    works, logistics, order: SECTION_ORDER, city: p.city, region: p.region, lat, lon, options: p.options, title, overheadPct: OVERHEAD.pct,
    object: { name: title, type: 'Жилой дом', area: r2(g.area), floors: p.floors,
      summary: `${title}: стены — ${WALL[p.walls].title} ${Math.round(p.wallThick * 1000)} мм, фундамент — ${foundationLabel(p)}, кровля — ${LABEL.roof[p.roof]} (${LABEL.roofCover[p.roofCover]}), фасад — ${LABEL.facade[p.facade]}${ins}, отделка — ${LABEL.finish[p.finish]}${p.sound.partitions || p.sound.slabs ? ', с шумоизоляцией' : ''}.` },
    assumptions: [
      `Геометрия: периметр ${n(g.P)} м, пятно ${n(g.S0)} м², ${heights}, остекление ${n(g.windows)} м², перегородки ≈${n(g.partitionLen)} м.п. на этаж. Объёмы посчитаны по размерам, а не «на квадратный метр».`,
      `Площадь ${n(g.area)} м² — по наружным размерам. Полы и потолки посчитаны внутри стен: ${n(g.usable)} м².`,
      `В итоге есть ${OVERHEAD.pct} % на организацию стройки: прораб, накладные и прибыль подрядчика. Нанимаете бригады сами — уберите эту строку.`,
      ...(p.finish === 'turnkey' ? ['Расчёт — по ценам бригад и магазинов. Строительная компания в Москве и области обычно берёт за дом под ключ дороже: 65–140 тыс. ₽ за м², смотря какие стены.'] : []),
      'Не входит: проект и согласования, подключение к сетям (газ, электричество, вода), благоустройство участка, мебель и техника.',
      ...notes,
    ],
  });
  return { ...result, params: p };
}

/**
 * Prices the lines with the city's weekly book and assembles the answer in the shape of «Смета по документам»:
 * sections of works with their materials, «Техника и доставка», the purchase list and the totals.
 */
export function build({ works, logistics, order, city, region = '', lat, lon, options, title, object, assumptions = [], overheadPct = 0 }) {
  const prices = resolvePrices(city, lat, lon, region);
  const zero = () => ({ low: 0, typical: 0, high: 0 });
  const add = (t, pr, q) => { t.low += pr.low * q; t.typical += pr.typical * q; t.high += pr.high * q; };
  const purchase = new Map();
  let realCount = 0, totalCount = 0;
  const seen = new Set();
  const count = (code, pr) => { if (seen.has(code)) return; seen.add(code); totalCount += 1; if (!pr.estimated) realCount += 1; };

  const sections = new Map();
  const numbering = new Map();
  for (const w of works) {
    const s = sections.get(w.section) || { title: w.section, works: zero(), materials: zero(), machines: zero(), items: [] };
    const n = (numbering.get(w.section) || 0) + 1; numbering.set(w.section, n);
    const item = BY_CODE.get(w.code);
    const price = prices.get(w.code); count(w.code, price);
    add(s.works, price, w.quantity);
    const materials = w.materials.map((m) => {
      const mi = BY_CODE.get(m.code);
      const mp = prices.get(m.code); count(m.code, mp);
      add(s.materials, mp, m.quantity);
      const line = purchase.get(m.code) || { key: m.code, name: mi.name, unit: mi.unit, quantity: 0, price: mp };
      line.quantity = fine(line.quantity + m.quantity); purchase.set(m.code, line);
      return { name: mi.name, unit: mi.unit, quantity: m.quantity, price: mp, sum: r2(mp.typical * m.quantity) };
    });
    const laborSum = r2(price.typical * w.quantity);
    s.items.push({ id: `${order.indexOf(w.section) + 1}.${n}`, section: w.section, name: item.name.replace(/ \(работа[^)]*\)| \(на [^)]*\)/g, '') + (w.label ? `: ${w.label}` : ''), unit: item.unit, quantity: w.quantity, basis: w.basis, confidence: 'medium', price, materials, machines: [], laborSum, sum: r2(laborSum + materials.reduce((t, m) => t + m.sum, 0)) });
    sections.set(w.section, s);
  }
  const ordered = order.filter((t) => sections.has(t)).map((t) => sections.get(t));
  const machinesRange = zero(), deliveryRange = zero();
  if (logistics.length) {
    const s = { title: 'Техника и доставка', works: zero(), materials: zero(), machines: zero(), items: [] };
    logistics.forEach((l, i) => {
      const item = BY_CODE.get(l.code);
      const price = prices.get(l.code); count(l.code, price);
      add(s.machines, price, l.quantity);
      add(item.kind === 'delivery' ? deliveryRange : machinesRange, price, l.quantity);
      const sum = r2(price.typical * l.quantity);
      s.items.push({ id: `Т${i + 1}`, section: s.title, name: item.name, unit: item.unit, quantity: l.quantity, basis: l.basis, confidence: 'medium', price, materials: [], machines: [], laborSum: sum, sum });
    });
    ordered.push(s);
  }
  const extra = { machines: machinesRange, delivery: deliveryRange };
  if (overheadPct > 0) {
    // Свой раздел и единица «%»: в закупку не попадает, доли разделов стройки не меняет, процент можно поправить.
    const all = totals(ordered, { contingencyPct: 0 }, extra);
    const price = { low: fine(all.low.subtotal / 100), typical: fine(all.typical.subtotal / 100), high: fine(all.high.subtotal / 100), example: '', sources: [], missing: false, estimated: true, note: OVERHEAD.note };
    const s = { title: OVERHEAD.section, works: zero(), materials: zero(), machines: zero(), items: [] };
    add(s.works, price, overheadPct);
    const sum = r2(price.typical * overheadPct);
    s.items.push({ id: `${order.length + 1}.1`, section: s.title, name: OVERHEAD.name, unit: '%', quantity: overheadPct, basis: OVERHEAD.basis, confidence: 'medium', price, materials: [], machines: [], laborSum: sum, sum });
    ordered.push(s);
  }

  const where = prices.coverage === 'city' ? `г. ${prices.city}` : prices.coverage === 'nearby' ? `ближайший город с ценами — ${prices.city} (${prices.distanceKm} км)` : prices.cities > 1 ? `медиана по городам России (${prices.cities})` : 'ориентир — по городам России цен пока нет';
  const date = prices.updatedAt ? String(prices.updatedAt).slice(0, 10).split('-').reverse().join('.') : null;
  return {
    title, city, createdAt: new Date().toISOString(), object,
    sections: ordered,
    materials: [...purchase.values()].map((l) => ({ ...l, quantity: COUNTABLE.test(l.unit) ? up(l.quantity) : l.unit === 'т' ? Math.round(l.quantity * 1000) / 1000 : r2(l.quantity) })),
    machines: ordered.find((s) => s.title === 'Техника и доставка')?.items.map((i) => ({ key: i.id, name: i.name, unit: i.unit, quantity: i.quantity, price: i.price })) || [],
    totals: totals(ordered, options, extra),
    options,
    assumptions: [`Цены: ${where}${date ? `, обновлены ${date}` : ''}. Реальные предложения со ссылками — ${realCount} из ${totalCount} позиций; остальные — ориентир (помечены *).`, ...assumptions],
    discrepancies: [],
    audit: { verdict: '', issues: [], added: 0 },
    sources: [],
    unpriced: 0,
    prices: { city: prices.city, coverage: prices.coverage, updatedAt: prices.updatedAt, real: realCount, total: totalCount },
  };
}

/** Cities people estimate houses in: the weekly collection prices them first (demand decides, not a fixed list). Координаты — до 0,1° (≈10 км). */
const demand = cityDemand('house-demand.json', { key: normalizePlace });
export const noteDemand = (city, lat, lon, client = '') => demand.note(city, { lat, lon }, client);
/** Для тестов и остановки: записать спрос сразу. */
export const flushDemand = demand.flush;

export { CATALOG };
