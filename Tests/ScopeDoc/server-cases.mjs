// Эталон для теста приложения (Tests/ScopeDoc): настоящий код сервера (assemble + totals из server/src/smeta.js)
// считает смету целиком, без части позиций и в другом налоговом режиме. Приложение пересчитывает смету на устройстве
// («в смете / опция / не надо») и должно прийти к тем же цифрам. Данные — выдуманные.
// Запуск: NODE_ENV=test DATA_DIR=<временная папка> node Tests/ScopeDoc/server-cases.mjs server/src/smeta.js <куда записать JSON>
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
const { assemble, totals, planTotals, taxOptions, unitKey } = await import(pathToFileURL(process.argv[2]).href);
const keyOf = (name, unit) => `${String(name).toLowerCase().replace(/ё/g, 'е').replace(/[^a-zа-я0-9]+/g, ' ').trim()}|${unitKey(unit)}`;
const P = (t, spread = 0.12) => ({ low: +(t * (1 - spread)).toFixed(2), typical: t, high: +(t * (1 + spread * 1.4)).toFixed(2) });
const W = (id, section, name, unit, quantity, price, materials = [], extra = {}) => ({ id, section, name, unit, quantity, basis: 'План, лист 1', confidence: 'high', price: P(price), materials, machines: [], ...extra });
const M = (name, unit, quantity) => ({ name, unit, norm: 1, waste: 5, quantity });
const works = [
  W('1.1', 'Отделка стен', 'Штукатурка стен по маякам', 'м²', 460, 780, [M('Штукатурка гипсовая 30 кг', 'мешок', 230), M('Грунт глубокого проникновения 10 л', 'шт', 12)]),
  W('1.2', 'Отделка стен', 'Шпаклёвка стен под окраску', 'м²', 960, 650, [M('Шпаклёвка финишная 20 кг', 'мешок', 96), M('Грунт глубокого проникновения 10 л', 'шт', 21)]),
  W('1.3', 'Отделка стен', 'Окраска стен моющейся краской', 'м²', 960, 480, [M('Краска моющаяся 10 л', 'шт', 39)]),
  W('2.1', 'Полы', 'Стяжка полусухая', 'м²', 400, 650, [M('Пескобетон М300 40 кг', 'мешок', 1100)]),
  W('2.2', 'Полы', 'Укладка керамогранита на пол', 'м²', 400, 1800, [M('Керамогранит 600×600', 'м²', 432.5), M('Клей плиточный 25 кг', 'мешок', 140)]),
  W('3.1', 'Электромонтажные работы', 'Прокладка кабеля ВВГнг 3×2,5', 'м', 2040, 120, [M('Кабель ВВГнг-LS 3×2,5', 'м', 2142)]),
  W('3.2', 'Электромонтажные работы', 'Монтаж розеток', 'шт', 140, 550, [M('Розетка с заземлением', 'шт', 140)]),
  W('4.1', 'Окна и двери', 'Окна ПВХ с монтажом', 'м²', 48.5, 2684.56, [M('Окно ПВХ двухкамерное', 'м²', 48.5)]),
  W('4.2', 'Окна и двери', 'Двери межкомнатные', 'шт', 32, 3000, [M('Дверь в комплекте', 'шт', 32)]),
  W('5.1', 'Пожарная безопасность', 'Автоматическая пожарная сигнализация и оповещение', 'м²', 420, 1050, [M('Оборудование АПС и СОУЭ', 'компл.', 1)], { added: true }),
];
const materialPrices = { 'Штукатурка гипсовая 30 кг': 410, 'Грунт глубокого проникновения 10 л': 1150, 'Шпаклёвка финишная 20 кг': 890, 'Краска моющаяся 10 л': 4700, 'Пескобетон М300 40 кг': 290,
  'Керамогранит 600×600': 1750, 'Клей плиточный 25 кг': 640, 'Кабель ВВГнг-LS 3×2,5': 123.81, 'Розетка с заземлением': 450, 'Окно ПВХ двухкамерное': 15250.45, 'Дверь в комплекте': 16000, 'Оборудование АПС и СОУЭ': 480000 };
const machines = [{ key: 'tower', name: 'вышка-тура', unit: 'мес', quantity: 4, basis: 'Высота 3 м', price: P(15000) }, { key: 'pump', name: 'пневмонагнетатель', unit: 'смена', quantity: 4, basis: 'Стяжка', price: P(6000) }];
const deliveries = [{ key: 'd1', name: 'Доставка материалов, рейс 5 т', unit: 'рейс', quantity: 7, basis: '32 т', price: P(12000) }, { key: 'd2', name: 'Подъём материалов манипулятором', unit: 'рейс', quantity: 2, basis: '', price: P(9500) }];

/** `own` — свои цены: номер строки или название материала → цена за единицу, без разброса. */
function estimate(removed, options, planned, own = {}) {
  const mine = (key, price) => (own[key] === undefined ? price : { low: own[key], typical: own[key], high: own[key] });
  const kept = works.filter((w) => !removed.includes(w.id)).map((w) => ({ ...w, price: mine(w.id, w.price) }));
  const purchase = new Map();
  for (const w of kept) for (const m of w.materials) {
    const key = keyOf(m.name, m.unit);
    const line = purchase.get(key) || { key, name: m.name, unit: m.unit, quantity: 0, price: mine(m.name, P(materialPrices[m.name])) };
    line.quantity += m.quantity; purchase.set(key, line);
  }
  const rented = (list, from) => list.map((m, i) => ({ ...m, price: mine(`Т${from + i + 1}`, m.price) })).filter((_, i) => !removed.includes(`Т${from + i + 1}`));
  const keptMachines = planned ? rented(machines, 0) : [];
  const keptDeliveries = planned && options.deliveryMode !== 'percent' ? rented(deliveries, machines.length) : [];
  const priced = { works: kept, materials: [...purchase.values()], machines: keptMachines, deliveries: keptDeliveries, planned };
  const sections = assemble(priced);
  return {
    title: 'Отделка офиса', city: 'Сочи', createdAt: '2026-12-22T10:00:00.000Z', object: { name: 'Офис', type: 'Нежилое помещение', area: 420 },
    sections, materials: priced.materials,
    machines: [...keptMachines.map((m) => ({ ...m, name: planned ? `Аренда: ${m.name}` : m.name })), ...keptDeliveries],
    totals: totals(sections, options, planned ? planTotals(priced) : null), options,
    assumptions: ['Высота потолка принята 3,0 м.'], unpriced: 0,
  };
}
const bases = [];
const sets = [[], ['4.1'], ['4.2'], ['4.1', '4.2'], ['1.2', '3.1', '5.1'], ['Т1'], ['Т3'], ['2.1', '2.2', 'Т2', 'Т4'], ['1.1', '1.2', '1.3', '2.1', '2.2', '3.1', '3.2', '4.1', '4.2']];
const owns = [
  { own: { '1.2': 500 }, removed: [] }, { own: { 'Грунт глубокого проникновения 10 л': 900 }, removed: [] }, { own: { 'Дверь в комплекте': 0 }, removed: [] },
  { own: { '4.1': 3100.5, 'Окно ПВХ двухкамерное': 12000.5, 'Клей плиточный 25 кг': 980, 'Т1': 10000 }, removed: [] },
  { own: { '2.1': 900, 'Краска моющаяся 10 л': 5200, 'Т2': 7500 }, removed: ['1.1', '4.2'] },
];
for (const taxMode of ['none', 'vat_on_top', 'vat_included', 'usn5', 'usn7']) {
  for (const deliveryMode of ['lines', 'percent']) {
    // Поля налога — как их пишет сервер: у УСН vatPct — 5 или 7, а не 22.
    const options = { ...taxOptions({ taxMode }), deliveryPct: 4, contingencyPct: 5, deliveryMode };
    const full = estimate([], options, true);
    const ids = new Set(full.sections.flatMap((s) => s.items.map((i) => i.id)));
    const cases = [];
    // Свои цены: та же смета, где сервер сразу посчитал бы по ним.
    const owned = owns.map(({ own, removed }) => ({ own, removed, expected: estimate(removed, options, true, own) }));
    bases.push({ taxMode, deliveryMode, full, cases, owned });
    for (const removed of sets) {
      if (!removed.every((id) => ids.has(id))) continue;
      // Пересчёт в другой налог: сервер считает ту же смету с другим режимом.
      for (const to of removed.length <= 1 ? ['', 'none', 'vat_on_top', 'usn5', 'vat_included'] : ['']) {
        const o2 = to ? { ...options, ...taxOptions({ taxMode: to }) } : options;
        cases.push({ removed, to, expected: estimate(removed, o2, true) });
      }
    }
  }
}
// Старая смета: техника по нормам в работах, доставка процентом, без плана аренды.
{
  const options = { vat: false, vatPct: 22, deliveryPct: 4, contingencyPct: 5 };
  works[3].machines = [{ name: 'Пневмонагнетатель', unit: 'смена', quantity: 4 }];
  const withMachines = (removed) => {
    const kept = works.filter((w) => !removed.includes(w.id));
    const purchase = new Map();
    for (const w of kept) for (const m of w.materials) { const key = keyOf(m.name, m.unit); const line = purchase.get(key) || { key, name: m.name, unit: m.unit, quantity: 0, price: P(materialPrices[m.name]) }; line.quantity += m.quantity; purchase.set(key, line); }
    const machs = kept.flatMap((w) => w.machines).map((m) => ({ key: keyOf(m.name, m.unit), name: m.name, unit: m.unit, quantity: m.quantity, price: P(6000) }));
    const priced = { works: kept, materials: [...purchase.values()], machines: machs, deliveries: [], planned: false };
    const sections = assemble(priced);
    return { title: 'Старая смета', city: 'Сочи', createdAt: '2026-01-10T10:00:00.000Z', sections, materials: priced.materials, machines: machs, totals: totals(sections, options, null), options, unpriced: 0 };
  };
  bases.push({ taxMode: 'old', deliveryMode: 'percent', full: withMachines([]), cases: [[], ['2.1'], ['4.1', '5.1']].map((removed) => ({ removed, to: '', expected: withMachines(removed) })) });
}
// Смета дома: своя цена человека — это смета, которую сервер посчитал бы с такой ценой города; тот же дом с другими размерами.
const houses = [];
{
  const next = (file) => import(pathToFileURL(path.join(path.dirname(path.resolve(process.argv[2])), file)).href);
  const [house, { config }] = [await next('house.js'), await next('config.js')];
  const folder = path.join(config.dataDir, 'house-prices'), city = 'Тестоград', book = path.join(folder, `${house.slug(city)}.json`);
  fs.mkdirSync(folder, { recursive: true });
  // Цены с «хвостом»: таких больше ни у кого в смете нет, по ним и видно, чья строка.
  const own = { w_strip: 21111, gasblock: 7900.5, w_electric: 1451, m_pump: 35123 };
  for (const taxMode of ['none', 'vat_on_top', 'usn5']) {
    const forms = [[10, 9, 1], [12, 10, 2]].map(([length, width, floors]) => ({ length, width, floors, foundations: floors > 1 ? ['bored', 'strip'] : ['strip'], walls: 'gasblock', finish: 'rough', city, options: { taxMode, contingencyPct: 5 } }));
    fs.rmSync(book, { force: true });
    const plain = forms.map((f) => house.estimate(f));
    fs.writeFileSync(book, JSON.stringify({ city, items: Object.fromEntries(Object.entries(own).map(([code, p]) => [code, { low: p, typical: p, high: p }])) }));
    const owned = forms.map((f) => house.estimate(f));
    // Как эти строки названы в самой смете: справочник пишет «… (на м²)», смета — без хвоста.
    const lines = owned[0].sections.flatMap((s) => s.items.flatMap((w) => [w, ...w.materials])), prices = Object.values(own);
    const names = Object.fromEntries(lines.filter((l) => prices.includes(l.price?.typical)).map((l) => [l.name, l.price.typical]));
    houses.push({ taxMode, own: names, plain, owned });
  }
  fs.rmSync(book, { force: true });
}
fs.writeFileSync(process.argv[3], JSON.stringify({ bases, houses }));
