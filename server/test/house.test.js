import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

test('house: quantities follow the geometry, sections and totals add up', async () => {
  const { config } = await import('../src/config.js');
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'house-'));
  const house = await import('../src/house.js');
  const r = house.estimate({ length: 12, width: 10, floors: 2, walls: 'gasblock', foundation: 'strip', finish: 'rough', city: 'Сочи' });
  const g = house.geometry(house.cleanParams({ length: 12, width: 10, floors: 2 }));
  assert.equal(g.P, 44);
  assert.equal(g.area, 240);
  const strip = r.sections.find((s) => s.title === 'Фундамент').items.find((i) => i.name.startsWith('Устройство ленточного'));
  assert.ok(Math.abs(strip.quantity - (44 + 12) * 0.4 * 1.5 * 1.02) < 0.05); // perimeter + inner bearing wall
  const sum = r.sections.reduce((t, s) => t + s.works.typical + s.materials.typical + s.machines.typical, 0);
  const t = r.totals.typical;
  assert.ok(Math.abs(sum - (t.works + t.materials + t.machines + t.delivery)) < 1);
  assert.ok(r.sections.some((s) => s.title === 'Техника и доставка'));
  assert.equal(r.prices.real, 0); // no weekly book yet — every price is a marked guide
  assert.ok(r.sections.every((s) => s.items.every((i) => i.price.estimated)));
});

test('house: a real weekly price replaces the guide; frame house on piles has no plaster and no screed', async () => {
  const { config } = await import('../src/config.js');
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'house-'));
  const house = await import('../src/house.js');
  fs.mkdirSync(path.join(config.dataDir, 'house-prices'));
  fs.writeFileSync(path.join(config.dataDir, 'house-prices', 'сочи.json'), JSON.stringify({ city: 'Сочи', lat: 43.59, lon: 39.72, updatedAt: '2026-11-24T00:00:00Z', items: { pile: { low: 3000, typical: 3300, high: 3800, sources: [{ title: 'x', url: 'https://x.ru' }] } } }));
  const r = house.estimate({ length: 9, width: 8, floors: 1, walls: 'frame', foundation: 'piles', finish: 'turnkey', city: 'Сочи' });
  const piles = r.sections.find((s) => s.title === 'Фундамент').items[0].materials[0];
  assert.equal(piles.price.typical, 3300);
  assert.ok(!piles.price.estimated);
  const finish = r.sections.find((s) => s.title === 'Внутренняя отделка').items.map((i) => i.name);
  assert.ok(!finish.some((n) => n.startsWith('Штукатурка')));
  assert.ok(!finish.some((n) => n.startsWith('Стяжка')));
  assert.throws(() => house.estimate({ walls: 'brick', foundation: 'piles' }), /сваи/);
});

test('metal: canopy, frame building and fence — steel by the metre of every profile, sections add up', async () => {
  const { config } = await import('../src/config.js');
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'metal-'));
  const metal = await import('../src/metal.js');
  const canopy = metal.estimate({ type: 'canopy', length: 6, width: 4, height: 2.7, roof: 'single', cover: 'polycarb', city: 'Сочи' });
  const fab = canopy.sections.find((s) => s.title === 'Металлокаркас').items[0];
  assert.ok(fab.quantity > 0.2 && fab.quantity < 0.8, `canopy steel ${fab.quantity} t`); // 6×4 canopy: a few hundred kg
  const hangar = metal.estimate({ type: 'hangar', length: 24, width: 12, height: 6, walls: 'sandwich', gates: 1, floor: true, city: 'Сочи' });
  const steel = hangar.sections.find((s) => s.title === 'Металлокаркас').items[0].quantity;
  assert.ok(steel / (24 * 12) * 1000 > 15 && steel / (24 * 12) * 1000 < 60, `hangar ${steel} t`); // 15–60 kg/m² for light frames
  assert.ok(hangar.sections.find((s) => s.title === 'Техника и доставка').items.some((i) => i.name.includes('автокрана')));
  const fence = metal.estimate({ type: 'fence', length: 50, height: 2, filling: 'profwall', gates: 1, wickets: 1, city: 'Сочи' });
  assert.equal(fence.sections.find((s) => s.title === 'Забор').items[0].quantity, 50);
  assert.equal(metal.cleanParams({ type: 'fence', length: 260 }).length, 260);
  assert.equal(metal.cleanParams({ type: 'hangar', length: 260 }).length, 200);
  for (const r of [canopy, hangar, fence]) {
    const sum = r.sections.reduce((t, s) => t + s.works.typical + s.materials.typical + s.machines.typical, 0);
    const t = r.totals.typical;
    assert.ok(Math.abs(sum - (t.works + t.materials + t.machines + t.delivery)) < 1);
  }
});

test('metal: tax mode as in the other estimates — УСН 5 % on top, old vat flag, none by default', async () => {
  const { config } = await import('../src/config.js');
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'metal-tax-'));
  const metal = await import('../src/metal.js');
  const params = { type: 'canopy', length: 6, width: 4, height: 2.7, roof: 'single', cover: 'polycarb', city: 'Сочи' };
  assert.equal(metal.cleanParams(params).options.taxMode, 'none');
  assert.equal(metal.cleanParams({ ...params, options: { vat: true } }).options.taxMode, 'vat_on_top');
  const usn = metal.cleanParams({ ...params, options: { taxMode: 'usn5', contingencyPct: 7 } }).options;
  assert.equal(usn.taxMode, 'usn5');
  assert.equal(usn.vat, true);
  assert.equal(usn.vatPct, 5);
  assert.equal(usn.contingencyPct, 7);
  const plain = metal.estimate(params).totals.typical;
  assert.equal(plain.vat, 0);
  const taxed = metal.estimate({ ...params, options: { taxMode: 'usn5' } }).totals.typical;
  assert.equal(taxed.taxMode, 'usn5');
  assert.ok(Math.abs(taxed.vat - taxed.subtotal * 0.05) < 0.01, `УСН 5 %: ${taxed.vat} of ${taxed.subtotal}`);
  assert.ok(Math.abs(taxed.total - taxed.subtotal * 1.05) < 0.01);
  // УСН with VAT keeps the materials at retail (no deduction of the shops' VAT).
  assert.ok(Math.abs(taxed.materials - plain.materials) < 0.01);
  const included = metal.estimate({ ...params, options: { taxMode: 'vat_included' } }).totals.typical;
  assert.equal(included.vat, 0);
  assert.ok(Math.abs(included.vatIncluded - included.total * 22 / 122) < 0.01);
});

test('house: floors up to 8 m, a basement and combined foundations', async () => {
  const { config } = await import('../src/config.js');
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'house-'));
  const house = await import('../src/house.js');
  // высота каждого этажа 2,2…8 м
  const p = house.cleanParams({ floors: 3, floorHeights: [3, 9, 1] });
  assert.deepEqual(p.floorHeights, [3, 8, 2.2]);
  const g = house.geometry(house.cleanParams({ length: 12, width: 10, floors: 2, floorHeights: [3, 6] }));
  assert.equal(g.H, 9);
  assert.ok(Math.abs(g.extGross - (44 * 9 + g.gables)) < 1e-6);
  // старая версия приложения: одна высота и один фундамент
  const legacy = house.cleanParams({ floors: 2, floorHeight: 3.2, foundation: 'piles', facade: 'plaster' });
  assert.deepEqual(legacy.floorHeights, [3.2, 3.2]);
  assert.deepEqual(legacy.foundations, ['piles']);
  assert.equal(legacy.facade, 'bark');
  // цоколь: котлован, плита, стены, дренаж, перекрытие над цоколем, площадь дома с цоколем
  const r = house.estimate({ length: 10, width: 8, floors: 1, basement: { on: true, height: 3, walls: 'monolith' }, walls: 'gasblock', city: 'Сочи' });
  const f = r.sections.find((s) => s.title === 'Фундамент').items.map((i) => i.name);
  assert.ok(f.some((n) => n.startsWith('Монолитные стены цокольного')));
  assert.ok(f.some((n) => n.startsWith('Пристенный дренаж')));
  assert.ok(!f.some((n) => n.startsWith('Устройство ленточного')));
  assert.equal(r.object.area, 160);
  assert.ok(r.sections.find((s) => s.title === 'Перекрытия').items.some((i) => i.basis.includes('над цоколем')));
  const fbs = house.estimate({ length: 10, width: 8, basement: { on: true, height: 2.4, walls: 'fbs' }, city: 'Сочи' });
  assert.ok(fbs.sections.find((s) => s.title === 'Фундамент').items.some((i) => i.name.startsWith('Монтаж стен цоколя из блоков ФБС')));
  assert.ok(fbs.sections.find((s) => s.title === 'Техника и доставка').items.some((i) => i.name.startsWith('Аренда автокрана')));
  // сваи + плита держат кирпич; одни винтовые сваи — нет
  const ps = house.estimate({ walls: 'brick', foundations: ['piles', 'slab'], city: 'Сочи' });
  const fs2 = ps.sections.find((s) => s.title === 'Фундамент').items.map((i) => i.name);
  assert.ok(fs2.some((n) => n.startsWith('Монтаж винтовых свай')) && fs2.some((n) => n.startsWith('Устройство монолитной фундаментной плиты')));
  assert.match(ps.object.summary, /свайно‑плитный/);
  assert.throws(() => house.estimate({ walls: 'keramzit', foundations: ['piles'] }), /сваи/);
  assert.doesNotThrow(() => house.estimate({ walls: 'keramzit', foundations: ['bored'] }));
  // сваи + лента: лента становится ростверком 0,7 м
  const pr = house.estimate({ length: 12, width: 10, walls: 'gasblock', foundations: ['bored', 'strip'], city: 'Сочи' });
  const strip = pr.sections.find((s) => s.title === 'Фундамент').items.find((i) => i.name.startsWith('Устройство ленточного'));
  assert.ok(Math.abs(strip.quantity - (44 + 12) * 0.4 * 0.7 * 1.02) < 0.05);
  // столбы сочетаются только сами с собой; УШП заменяет плиту
  assert.deepEqual(house.cleanParams({ foundations: ['columns', 'strip'] }).foundations, ['strip']);
  assert.deepEqual(house.cleanParams({ foundations: ['ushp', 'slab', 'piles'] }).foundations, ['ushp', 'piles']);
});

test('house: walls, roofs, facade insulation and sound insulation', async () => {
  const { config } = await import('../src/config.js');
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'house-'));
  const house = await import('../src/house.js');
  const mats = (r) => r.sections.flatMap((s) => s.items.flatMap((i) => i.materials.map((m) => m.name)));
  // керамзитоблок и другие стены — свои материалы и толщины
  const k = house.estimate({ walls: 'keramzit', wallThick: 390, city: 'Сочи' });
  assert.ok(mats(k).some((n) => n.startsWith('Керамзитобетонный блок')));
  assert.equal(house.cleanParams({ walls: 'brick', wallThick: 380 }).wallThick, 0.38);
  assert.equal(house.cleanParams({ walls: 'brick', wallThick: 123 }).wallThick, 0.51);
  for (const walls of ['foam', 'polystyrene', 'arbolit', 'icf', 'sip', 'log', 'timber', 'frame', 'ceramic']) {
    const r = house.estimate({ walls, foundations: ['slab'], city: 'Сочи' });
    assert.ok(r.totals.typical.total > 0, walls);
  }
  // крыши: односкатная — один желоб, мансарда добавляет жилую площадь и утепление кровли
  const shed = house.estimate({ length: 10, width: 8, roof: 'shed', pitch: 15, city: 'Сочи' });
  const gutter = shed.sections.find((s) => s.title === 'Кровля').items.find((i) => i.name.startsWith('Монтаж водосточной'));
  assert.equal(gutter.quantity, 11);
  const mansard = house.estimate({ length: 10, width: 8, roof: 'mansard', city: 'Сочи' });
  assert.equal(mansard.object.area, 80 + 60);
  assert.ok(mansard.sections.find((s) => s.title === 'Кровля').items.some((i) => i.name.startsWith('Утепление кровли')));
  for (const roof of ['hip', 'half_hip', 'tent', 'cross', 'flat']) assert.ok(house.estimate({ roof, city: 'Сочи' }).totals.typical.total > 0, roof);
  const tile = house.estimate({ roofCover: 'ceramic', city: 'Сочи' });
  assert.ok(mats(tile).some((n) => n.startsWith('Керамическая черепица')));
  // фасад: минвата 150 мм под короед — «мокрый фасад»; вентфасад с пенопластом → минвата
  const wet = house.estimate({ length: 10, width: 8, facade: 'bark', facadeInsulation: { material: 'wool', thickness: 150 }, city: 'Сочи' });
  const fa = wet.sections.find((s) => s.title === 'Фасад').items;
  const insul = fa.find((i) => i.name.startsWith('Утепление фасада'));
  assert.ok(insul);
  const wool = insul.materials.find((m) => m.name.startsWith('Минвата фасадная'));
  assert.ok(Math.abs(wool.quantity - insul.quantity * 1.5 * 1.05) < 0.1);
  const vent = house.estimate({ facade: 'fibrocement', facadeInsulation: { material: 'eps', thickness: 100 }, city: 'Сочи' });
  assert.ok(mats(vent).some((n) => n.startsWith('Минвата фасадная')) && !mats(vent).some((n) => n.startsWith('Пенополистирол фасадный')));
  assert.ok(vent.assumptions.some((a) => a.includes('негорючая минвата')));
  const plain = house.estimate({ facade: 'bark', city: 'Сочи' });
  assert.ok(!plain.sections.find((s) => s.title === 'Фасад').items.some((i) => i.name.startsWith('Утепление фасада')));
  // шумоизоляция — только если выбрана
  const quiet = house.estimate({ floors: 2, sound: { partitions: true, slabs: true }, city: 'Сочи' });
  const names = quiet.sections.flatMap((s) => s.items.map((i) => i.name));
  assert.ok(names.some((n) => n.startsWith('Шумоизоляция перегородок')) && names.some((n) => n.startsWith('Шумоизоляция перекрытий')));
  assert.ok(!plain.sections.flatMap((s) => s.items.map((i) => i.name)).some((n) => n.startsWith('Шумоизоляция')));
});

test('house: bags and pieces are rounded up once in the purchase list; works are priced from the fractional quantities', async () => {
  const { config } = await import('../src/config.js');
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'house-'));
  const house = await import('../src/house.js');
  const p = house.cleanParams({ length: 12, width: 10, floors: 2, walls: 'gasblock', foundation: 'strip', finish: 'turnkey', city: 'Сочи' });
  const { works } = house.lines(p);
  const perWork = new Map();
  for (const w of works) for (const m of w.materials) perWork.set(m.code, [...(perWork.get(m.code) || []), m.quantity]);
  const r = house.estimate({ length: 12, width: 10, floors: 2, walls: 'gasblock', foundation: 'strip', finish: 'turnkey', city: 'Сочи' });
  for (const line of r.materials) {
    const parts = perWork.get(line.key) || [];
    const total = parts.reduce((a, b) => a + b, 0);
    if (['шт', 'мешок'].includes(line.unit)) {
      assert.equal(line.quantity, Math.ceil(total - 1e-9), line.name); // one rounding for the whole purchase
      assert.ok(line.quantity <= parts.reduce((a, b) => a + Math.ceil(b - 1e-9), 0), line.name);
    }
  }
  const bagged = r.materials.filter((l) => l.unit === 'мешок');
  assert.ok(bagged.length > 0);
  // The cost of a work's materials uses what the work really needs, not whole bags.
  const plaster = r.sections.find((s) => s.title === 'Внутренняя отделка').items.find((i) => i.name.startsWith('Штукатурка'));
  const gypsum = plaster.materials[0];
  assert.ok(Math.abs(gypsum.sum - gypsum.price.typical * gypsum.quantity) < 0.01);
});

test('house: the base guide follows the region when a city has no prices; tax mode reaches the totals', async () => {
  const { config } = await import('../src/config.js');
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'house-'));
  const house = await import('../src/house.js');
  const { regionFactor } = await import('../src/house-catalog.js');
  assert.deepEqual(regionFactor('Москва'), { labor: 1, materials: 1 });
  assert.equal(regionFactor('Воронеж').labor, 0.85);
  assert.equal(regionFactor('Анапа', 'Краснодарский край').labor, 0.8); // the region, not the city of Krasnodar
  assert.equal(regionFactor('Тула').labor, 0.8);
  const moscow = house.estimate({ length: 10, width: 8, city: 'Москва' });
  const voronezh = house.estimate({ length: 10, width: 8, city: 'Воронеж' });
  assert.ok(voronezh.totals.typical.works < moscow.totals.typical.works * 0.9);
  assert.ok(Math.abs(voronezh.totals.typical.materials - moscow.totals.typical.materials) < 1); // materials: the same chains
  const work = voronezh.sections[0].items[0];
  assert.match(work.price.note, /×0,85/);
  const vat = house.estimate({ length: 10, width: 8, city: 'Москва', options: { taxMode: 'vat_included' } });
  assert.equal(vat.options.taxMode, 'vat_included');
  assert.ok(vat.totals.typical.vatIncluded > 0 && vat.totals.typical.vat === 0);
  const legacy = house.estimate({ length: 10, width: 8, city: 'Москва', options: { vat: true } });
  assert.equal(legacy.options.taxMode, 'vat_on_top');
  assert.ok(legacy.totals.typical.vat > 0);
});

test('metal: the region sets the guide where a city has no prices, exactly as in the house estimate', async () => {
  const { config } = await import('../src/config.js');
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'metal-region-'));
  const metal = await import('../src/metal.js');
  const house = await import('../src/house.js');
  const canopy = { type: 'canopy', length: 6, width: 4, height: 2.7, roof: 'single', cover: 'polycarb' };
  const types = [canopy, { type: 'hangar', length: 24, width: 12, height: 6, gates: 1, floor: true }, { type: 'fence', length: 50, height: 2, gates: 1, wickets: 1 }];
  // Коэффициенты строк: работы, техника и доставка — первый, материалы — второй.
  const factors = (r) => {
    const items = r.sections.filter((s) => s.title !== 'Организация стройки').flatMap((s) => s.items);
    return { labor: [...new Set(items.map((i) => i.price.regional))], materials: [...new Set(items.flatMap((i) => i.materials.map((m) => m.price.regional)))] };
  };
  const khimki = { city: 'Химки', region: 'Московская область' };
  for (const type of types) {
    assert.deepEqual(factors(metal.estimate({ ...type, ...khimki })), { labor: [0.95], materials: [1] }, type.type);
    // Прежние сборки область не присылают: для них всё как было.
    assert.deepEqual(factors(metal.estimate({ ...type, city: 'Химки' })), { labor: [0.8], materials: [1] });
  }
  assert.deepEqual(factors(metal.estimate({ ...canopy, ...khimki })), factors(house.estimate({ length: 10, width: 8, ...khimki })));
  // Город из таблицы главнее своей области; у севера дороже и материалы.
  assert.deepEqual(factors(metal.estimate({ ...canopy, city: 'Москва', region: 'Московская область' })).labor, [1]);
  assert.deepEqual(factors(metal.estimate({ ...canopy, city: 'Сочи', region: 'Краснодарский край' })).labor, [0.9]);
  assert.deepEqual(factors(metal.estimate({ ...canopy, city: 'Ноябрьск', region: 'Ямало-Ненецкий автономный округ' })), { labor: [1.2], materials: [1.25] });
  const near = metal.estimate({ ...canopy, ...khimki }), far = metal.estimate({ ...canopy, city: 'Химки' });
  assert.ok(Math.abs(near.totals.typical.works / far.totals.typical.works - 0.95 / 0.8) < 0.01);
  assert.ok(Math.abs(near.totals.typical.materials - far.totals.typical.materials) < 1);
  assert.match(near.sections[0].items[0].price.note, /×0,95 для региона/);
  // Странная область ничего не ломает.
  assert.deepEqual(factors(metal.estimate({ ...canopy, city: 'Химки', region: { x: 1 } })).labor, [0.8]);
  assert.equal(metal.cleanParams({ ...canopy, region: ` ${'я'.repeat(300)}` }).region.length, 80);
});
