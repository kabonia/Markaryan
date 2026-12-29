// Полнота и объёмы сметы дома: всё, без чего дом не достроить, есть по одному разу, а количества сходятся с расчётом на бумаге.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'house-volumes-'));
const house = await import('../src/house.js');
const { CATALOG, BY_CODE, OVERHEAD } = await import('../src/house-catalog.js');

const near = (a, b, eps = 0.02) => assert.ok(Math.abs(a - b) <= eps, `${a} ≠ ${b}`);
const open = (body) => {
  const r = house.estimate({ city: 'Москва', ...body });
  const items = r.sections.flatMap((s) => s.items);
  return { r, items, item: (start) => items.find((i) => i.name.startsWith(start)), section: (title) => r.sections.find((s) => s.title === title) };
};
const mat = (item, start) => item.materials.find((m) => m.name.startsWith(start))?.quantity ?? 0;
const GAS = { length: 10, width: 6, floors: 2, walls: 'gasblock', foundations: ['slab'], finish: 'turnkey' };
const FRAME = { length: 10, width: 8, floors: 1, walls: 'frame', foundations: ['piles'], finish: 'turnkey' };
const BRICK = { length: 12, width: 12, floors: 1, walls: 'brick', basement: { on: true, height: 2.7 }, finish: 'turnkey' };

test('организация стройки: 20 % от всех строк, своим разделом, без закупки; уберут строку — сумма сойдётся', () => {
  const { r, items, section } = open(GAS);
  const own = section('Организация стройки');
  assert.equal(r.sections.at(-1), own);
  assert.equal(own.items.length, 1);
  const line = own.items[0], t = r.totals.typical;
  assert.match(line.name, /прораб, накладные и прибыль подрядчика/);
  assert.match(line.basis, /нанимаете бригады сами — уберите строку/);
  assert.deepEqual([line.unit, line.quantity, line.materials], ['%', OVERHEAD.pct, []]);
  const rest = items.filter((i) => i !== line).reduce((s, i) => s + i.sum, 0);
  near(line.sum, rest * OVERHEAD.pct / 100, 5);
  near(rest + line.sum, t.works + t.materials + t.machines + t.delivery, 5);
  assert.ok(own.works.low < own.works.typical && own.works.typical < own.works.high);
  assert.ok(!r.materials.some((m) => /Организация/.test(m.name)));
  assert.ok(!CATALOG.some((i) => i.unit === '%'), 'процент не ищут на рынке');
  assert.ok(r.assumptions.some((a) => /уберите эту строку/.test(a)));
  // Налог на саму строку не влияет: он начисляется сверху, как и на остальные.
  near(open({ ...GAS, options: { taxMode: 'vat_on_top' } }).section('Организация стройки').works.typical, own.works.typical, 0.01);
});

test('пол первого этажа: есть у дома на сваях и столбах, нет — на ленте, плите и УШП', () => {
  const floor = (foundations, walls = 'frame') => open({ ...FRAME, foundations, walls }).item('Деревянное перекрытие по балкам: пол первого этажа');
  const f = floor(['piles']);
  assert.deepEqual([f.quantity, mat(f, 'Минеральная вата'), mat(f, 'Плита OSB'), mat(f, 'Ветро')], [80, 160, 84, 176]);
  assert.ok(floor(['columns']) && floor(['bored'], 'gasblock'));
  for (const kind of ['strip', 'slab', 'ushp']) assert.equal(floor([kind]), undefined, kind);
});

test('каркас и СИП: гипсокартон под шпаклёвку и плитку; брус и бревно — шлифовка и масло', () => {
  for (const walls of ['frame', 'sip']) {
    const h = open({ ...FRAME, walls }), g = house.geometry(house.cleanParams({ ...FRAME, walls }));
    const board = h.item('Обшивка стен гипсокартоном');
    near(board.quantity, g.extNet - g.gables + g.bearing * g.H * 2 + g.partitions * 2);
    near(board.quantity, h.item('Шпаклёвка и покраска').quantity + 23);
    near(mat(board, 'Гипсокартон'), board.quantity * 1.05);
  }
  assert.ok(open({ ...FRAME, finish: 'rough' }).item('Обшивка стен гипсокартоном'));
  assert.equal(open({ ...FRAME, finish: 'shell' }).item('Обшивка стен гипсокартоном'), undefined);
  const log = open({ ...FRAME, walls: 'log' }), g = house.geometry(house.cleanParams({ ...FRAME, walls: 'log' }));
  near(log.item('Обшивка стен гипсокартоном').quantity, g.partitions * 2);
  near(log.item('Шпаклёвка и покраска').quantity, g.partitions * 2 - 23);
  near(log.item('Шлифовка и покрытие маслом').quantity, g.extNet - g.gables + g.bearing * g.H * 2);
  assert.equal(open(GAS).item('Обшивка стен гипсокартоном'), undefined);
});

test('лестница на каждый подъём: второй этаж, мансарда, цоколь; высокий этаж — два марша', () => {
  const stairs = (body) => open(body).items.filter((i) => /лестниц/i.test(i.name)).map((i) => [i.name.split(' ')[1].slice(0, 6), i.quantity]);
  assert.deepEqual(stairs(GAS), [['деревя', 1]]);
  assert.deepEqual(stairs({ ...GAS, finish: 'rough' }), [['моноли', 1]]);
  assert.deepEqual(stairs({ ...FRAME, floors: 2, finish: 'shell' }), [['чернов', 1]]);
  assert.deepEqual(stairs(FRAME), []);
  assert.deepEqual(stairs({ ...GAS, floors: 3, roof: 'mansard', basement: { on: true } }), [['деревя', 4]]);
  assert.deepEqual(stairs({ ...GAS, floorHeights: [6, 3] }), [['деревя', 2]]);
});

test('цоколь: внутренняя несущая стена, котлован на всю глубину, лишний грунт вывозится', () => {
  const { items, item } = open(BRICK);
  near(item('Монолитные стены цокольного').quantity, (48 + 12) * 2.7 * 0.3 * 1.03);
  near(item('Монолитные стены цокольного').materials[2].quantity, 60 * 2.7 * 2 * 0.025 * 0.5, 0.01);
  near(open({ ...BRICK, basement: { on: true, height: 2.4, walls: 'fbs' } }).item('Монтаж стен цоколя из блоков').quantity, Math.ceil(60 / 2.4) * 4);
  // Пол на 1,35 м ниже земли, под ним 0,8 м плиты, подушки и утеплителя.
  const dig = item('Разработка грунта').quantity, back = item('Обратная засыпка').quantity;
  near(dig, 14 * 14 * (1.35 + 0.8));
  near(back, (196 - 12.6 ** 2) * 0.8 + (196 - 144) * 1.35);
  assert.equal(item('Вывоз грунта').quantity, Math.ceil((dig - back) * 1.7 / 20));
  near(open({ ...BRICK, basement: { on: true, height: 2.7, insulate: false } }).item('Разработка грунта').quantity, 196 * 2.05);
  assert.ok(items.findIndex((i) => i.name.startsWith('Разработка')) < items.findIndex((i) => i.name.startsWith('Обратная')));
});

test('полы, стяжка и потолки — внутри стен, площадь дома — по наружным размерам', () => {
  const { r, item } = open(GAS);
  const inside = 2 * (9.2 * 5.2 - 0.35 * 60 * 0.1);
  near(item('Натяжной потолок').quantity, inside);
  near(item('Стяжка').quantity, inside);
  near(item('Укладка ламината').quantity, inside - 12);
  assert.equal(r.object.area, 120);
  assert.ok(r.assumptions.some((a) => /120 м² — по наружным размерам.*91,48 м²/.test(a)));
  // Цоколь — между своими стенами 300 мм, несущая и перегородки вычтены.
  const g = house.geometry(house.cleanParams(BRICK));
  near(g.usable, (10.98 ** 2 - 10.98 * 0.38 - 5.04) + (11.4 ** 2 - 11.4 * 0.3 - 2.88));
});

test('облицовка: 52 кг раствора на м², а не сто', () => {
  const f = open({ ...GAS, facade: 'facing' }).item('Облицовка фасада кирпичом');
  near(mat(f, 'Кладочная смесь') * 25 / f.quantity, 52.5);
});

test('одно и то же не оплачено дважды: песок, экскаватор, обрешётка сайдинга', () => {
  const { items, item } = open(GAS);
  assert.match(item('Доставка сыпучих').basis, /^11,75 т щебня/);
  assert.equal(item('Доставка сыпучих').quantity, 1);
  for (const body of [GAS, BRICK, { ...GAS, foundations: ['strip'] }, { ...GAS, foundations: ['ushp'] }]) {
    const names = open(body).items.map((i) => i.name);
    assert.equal(names.filter((n) => /экскаватор/i.test(n)).length, 1, JSON.stringify(body));
  }
  // Меньше 50 м³ — одна смена целиком, больше — по кубометрам.
  assert.deepEqual([item('Разработка грунта').unit, item('Разработка грунта').quantity], ['смена', 1]);
  assert.match(item('Разработка грунта').basis, /34,98 м³/);
  assert.equal(open(BRICK).item('Разработка грунта').unit, 'м³');
  assert.ok(!items.some((i) => i.materials.some((m) => m.name.startsWith('Обрешётка и контробрешётка'))));
  const siding = open({ ...FRAME, facade: 'siding' }).item('Монтаж сайдинга');
  assert.deepEqual([mat(siding, 'Виниловый сайдинг') > 0, mat(siding, 'Обрешётка')], [true, 0]);
  assert.ok(mat(open({ ...FRAME, facade: 'planken' }).item('Монтаж планкена'), 'Обрешётка') > 0);
});

test('перемычки, отмостка, дымоход, вентиляция и вывоз мусора — в смете', () => {
  const { item } = open(GAS);
  const openings = (16.8 / 2.7) * 1.9 + 1.3, doors = 9 * 1.3;
  near(item('Устройство перемычек').quantity, openings + doors);
  near(mat(item('Устройство перемычек'), 'Перемычка'), openings * 3 + doors);
  assert.equal(item('Устройство бетонной отмостки').quantity, 36);
  assert.equal(item('Монтаж вытяжной вентиляции').quantity, 3);
  assert.ok(item('Монтаж дымохода') && item('Вывоз строительного мусора'));
  assert.equal(open({ ...GAS, engineering: { heating: 'electric' } }).item('Монтаж дымохода'), undefined);
  const frame = open(FRAME);
  assert.equal(frame.item('Устройство перемычек'), undefined);
  assert.equal(frame.item('Устройство бетонной отмостки'), undefined);
  assert.equal(open({ ...GAS, finish: 'shell' }).item('Устройство бетонной отмостки'), undefined);
});

test('плоская крыша: парапет 0,6 м есть в кладке и на фасаде, внутри его не штукатурят', () => {
  const flat = open({ ...GAS, roof: 'flat' }), g = house.geometry(house.cleanParams({ ...GAS, roof: 'flat' }));
  near(flat.item('Кладка стен из газобетона').quantity, (32 * (5.6 + 0.6) - 16.8 - 2.1) * 0.4 * 1.04);
  assert.match(flat.item('Кладка стен из газобетона').basis, /с парапетом/);
  near(flat.item('Штукатурка стен').quantity, 32 * 5.6 - 18.9 + g.partitions * 2);
  assert.match(open(GAS).item('Кладка стен из газобетона').basis, /с фронтонами/);
});

test('в одном разделе нет двух работ с одним названием — ни у какого дома', () => {
  for (const walls of Object.keys(house.THICK)) for (const roof of ['gable', 'mansard', 'flat']) for (const on of [false, true]) {
    for (const foundations of [['bored', 'strip', 'slab'], ['slab']]) {
      const { r } = open({ length: 10, width: 8, floors: 2, walls, roof, foundations, basement: { on }, facade: 'clinker', slabs: 'wood', sound: { partitions: true, slabs: true }, finish: 'turnkey' });
      for (const s of r.sections) assert.equal(new Set(s.items.map((i) => i.name)).size, s.items.length, `${walls} ${roof}: ${s.items.map((i) => i.name)}`);
      assert.ok(r.sections.every((s) => s.items.every((i) => i.quantity > 0 && i.sum > 0)), `${walls} ${roof}`);
    }
  }
  assert.ok(CATALOG.every((i) => i.name && i.unit && i.base > 0) && BY_CODE.size === CATALOG.length);
});

test('под ключ: сантехника и гидроизоляция — на каждый санузел; собственная смета не вызывает замечаний', () => {
  for (const body of [GAS, FRAME, BRICK, { ...FRAME, walls: 'sip', roof: 'mansard' }]) {
    const { items, item } = open(body), rooms = house.geometry(house.cleanParams(body)).bathrooms;
    assert.deepEqual([item('Установка сантехники').quantity, mat(item('Установка сантехники'), 'Комплект сантехники')], [rooms, rooms]);
    assert.deepEqual([item('Гидроизоляция санузлов').quantity, mat(item('Гидроизоляция санузлов'), 'Обмазочная гидроизоляция')], [rooms * 10, rooms * 10]);
    // Слова, по которым приложение ищет забытое в разделе отделки.
    const finish = items.filter((i) => i.section === 'Внутренняя отделка').flatMap((i) => [i.name, ...i.materials.map((m) => m.name)]).join(' ').toLowerCase();
    for (const word of ['гидроизол', 'затирк', 'грунт', 'шпакл', 'подложк']) assert.ok(finish.includes(word), `${body.walls}: ${word}`);
  }
  assert.match(open(GAS).item('Стяжка').name, /демпферной лентой/);
  const rough = open({ ...GAS, finish: 'rough' });
  assert.ok(!rough.item('Установка сантехники') && !rough.item('Гидроизоляция санузлов'));
});

test('лёгкие стены: между этажами балки без стяжки, плита — только над цоколем; тяжёлые держат плиту везде', () => {
  const floors = (body) => open(body).items.filter((i) => i.section === 'Перекрытия' && /монолит|пустот|над цоколем|между этажами|под крышей/i.test(i.name))
    .map((i) => [i.name.split(' ')[0], i.name.split(': ').at(-1), i.quantity]);
  for (const walls of ['frame', 'sip', 'timber', 'log']) {
    const body = { ...FRAME, walls, floors: 2, basement: { on: true } }, g = house.geometry(house.cleanParams(body));
    assert.deepEqual(floors(body), [['Монолитное', 'над цоколем', 16], ['Деревянное', 'между этажами', 80]], walls);
    near(open(body).item('Стяжка').quantity, g.basementIn + g.floorIn);
    assert.deepEqual(floors({ ...body, basement: { on: false }, roof: 'flat' }), [['Деревянное', 'между этажами', 80], ['Деревянное', 'под крышей', 80]], walls);
  }
  const heavy = { ...FRAME, walls: 'gasblock', floors: 2, basement: { on: true } }, g = house.geometry(house.cleanParams(heavy));
  assert.deepEqual(floors(heavy), [['Монолитное', 'над цоколем', 16], ['Монолитное', 'между этажами', 16]]);
  near(open(heavy).item('Стяжка').quantity, g.basementIn + g.floorIn * 2);
  // Кран для пустотных плит считается по всей площади сразу, а не по этажам.
  assert.equal(open({ ...heavy, slabs: 'hollow' }).item('Аренда автокрана').quantity, 2);
  assert.equal(open({ ...heavy, walls: 'frame', slabs: 'hollow' }).item('Аренда автокрана').quantity, 1);
});

test('УШП греет первый этаж: радиаторы — только выше', () => {
  const rads = (body) => open({ ...FRAME, walls: 'gasblock', ...body }).item('Монтаж радиатора')?.quantity;
  assert.equal(rads({ foundations: ['ushp'] }), undefined);
  assert.equal(rads({ foundations: ['ushp'], floors: 2 }), 7);
  assert.equal(rads({ foundations: ['slab'], floors: 2 }), 14);
  assert.equal(rads({ foundations: ['ushp'], basement: { on: true } }), 14);
  assert.ok(open({ ...FRAME, walls: 'gasblock', foundations: ['ushp'] }).item('Монтаж и обвязка котла'));
});

test('плоская крыша: воронки с трубой и крышки на весь парапет', () => {
  const roof = (body) => { const { item } = open({ ...GAS, roof: 'flat', ...body }); return [item('Монтаж водостока плоской')?.quantity, item('Монтаж крышек парапета')?.quantity]; };
  assert.deepEqual(roof({}), [2, 32]);
  assert.deepEqual(roof({ length: 25, width: 12 }), [3, 74]);
  assert.deepEqual(roof({ roof: 'gable' }), [undefined, undefined]);
});

test('цена дома под ключ — в вилке рынка конца 2026 года', () => {
  // Тыс. ₽ за м² внутри наружных стен: так считают площадь компании и кадастр.
  const perMetre = (body) => {
    const { r } = open(body), p = house.cleanParams(body), g = house.geometry(p), t = 2 * g.wall.thick;
    const inside = (g.L - t) * (g.W - t) * (g.F + (g.attic ? 0.75 : 0)) + (g.basement ? (g.L - 0.6) * (g.W - 0.6) : 0);
    return r.totals.typical.total / inside / 1000;
  };
  for (const [body, low, high] of [[GAS, 80, 125], [FRAME, 65, 100], [{ ...FRAME, walls: 'sip', length: 9, width: 9, roof: 'mansard' }, 60, 100], [BRICK, 80, 140]]) {
    const v = perMetre(body);
    assert.ok(v >= low && v <= high, `${body.walls}: ${v}`);
  }
});
