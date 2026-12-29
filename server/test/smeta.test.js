import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

test('material quantity = work × norm × (1 + waste), fractional per work', async () => {
  const { materialQuantity } = await import('../src/smeta.js');
  assert.equal(materialQuantity(100, 0.3, 5, 'м³'), 31.5);
  assert.equal(materialQuantity(10, 1.25, 10, 'шт'), 13.75); // pieces are rounded up once, in the purchase list
  assert.equal(materialQuantity(10, 0, 10, 'м²'), 0);
  assert.equal(materialQuantity(10, 1, 400, 'м²'), 14); // waste is capped at 40 %
  assert.equal(materialQuantity(3, 0.001, 0, 'т'), 0.003); // small fractions of a ton survive until they are summed
});

test('a pack used by several works is rounded up once for the purchase, not once per work', async () => {
  const { materialQuantity, aggregateMaterials } = await import('../src/smeta.js');
  // Грунт: 0,3 упаковки на каждую из шести работ — это 2 упаковки, а не 6.
  const works = Array.from({ length: 6 }, (_, i) => ({ id: String(i + 1), materials: [{ name: 'Грунт глубокого проникновения 10 л', unit: 'упак', quantity: materialQuantity(1, 0.3, 0, 'упак') }] }));
  const [primer] = aggregateMaterials(works);
  assert.equal(primer.quantity, 2);
  assert.equal(primer.usedIn.length, 6);
  // Bags of plaster in two works: 2,4 + 1,2 bags → 4 bags to buy.
  const bags = aggregateMaterials([
    { id: 'a', materials: [{ name: 'Штукатурка гипсовая 30 кг', unit: 'мешок', quantity: materialQuantity(8, 0.3, 0, 'мешок') }] },
    { id: 'b', materials: [{ name: 'Штукатурка гипсовая 30 кг', unit: 'мешок', quantity: materialQuantity(4, 0.3, 0, 'мешок') }] },
  ]);
  assert.equal(bags[0].quantity, 4);
});

test('same material over several works becomes one purchase line', async () => {
  const { aggregateMaterials } = await import('../src/smeta.js');
  const lines = aggregateMaterials([
    { id: '1', materials: [{ name: 'Бетон B25', unit: 'м³', quantity: 10.2 }, { name: 'Арматура А500С Ø12', unit: 'т', quantity: 1.1 }] },
    { id: '2', materials: [{ name: 'бетон  B25', unit: 'м³', quantity: 5.1 }] },
  ]);
  assert.equal(lines.length, 2);
  const concrete = lines.find((l) => l.unit === 'м³');
  assert.equal(concrete.quantity, 15.3);
  assert.deepEqual(concrete.usedIn, ['1', '2']);
});

test('totals: delivery on materials, contingency on direct costs, no tax by default', async () => {
  const { totals } = await import('../src/smeta.js');
  const p = (x) => ({ low: x, typical: x, high: x });
  const t = totals([{ works: p(100_000), materials: p(200_000), machines: p(50_000) }], { deliveryPct: 5, contingencyPct: 10 });
  assert.equal(t.typical.delivery, 10_000);
  assert.equal(t.typical.contingency, 36_000);
  assert.equal(t.typical.subtotal, 396_000);
  assert.equal(t.typical.vat, 0);
  assert.equal(t.typical.total, 396_000);
  assert.equal(t.typical.taxMode, 'none');
});

test('totals: VAT 22 % on top does not tax retail materials twice; «в том числе», УСН 5 % / 7 %, самозанятый', async () => {
  const { totals, taxOptions } = await import('../src/smeta.js');
  const p = (x) => ({ low: x, typical: x, high: x });
  const sections = [{ works: p(100_000), materials: p(244_000), machines: p(0) }];
  const opts = { deliveryMode: 'lines', deliveryPct: 0, contingencyPct: 0 };
  // Old apps send vat: true — VAT on top, materials net of the VAT already in the shop price.
  const onTop = totals(sections, { ...opts, vat: true }).typical;
  assert.equal(onTop.taxMode, 'vat_on_top');
  assert.equal(Math.round(onTop.materials), 200_000);
  assert.equal(onTop.materialsRetail, 244_000);
  assert.equal(Math.round(onTop.subtotal), 300_000);
  assert.equal(Math.round(onTop.vat), 66_000);
  assert.equal(Math.round(onTop.total), 366_000);
  // «НДС в том числе»: the total stays, the VAT inside is shown.
  const included = totals(sections, { ...opts, taxMode: 'vat_included' }).typical;
  assert.equal(included.vat, 0);
  assert.equal(included.total, 344_000);
  assert.equal(Math.round(included.vatIncluded), Math.round(344_000 * 22 / 122));
  // УСН с НДС 5 % / 7 %: no input VAT deduction — materials at retail, the reduced VAT on top.
  const usn5 = totals(sections, { ...opts, taxMode: 'usn5' }).typical;
  assert.equal(usn5.materials, 244_000);
  assert.equal(Math.round(usn5.vat), Math.round(344_000 * 0.05));
  assert.equal(Math.round(totals(sections, { ...opts, taxMode: 'usn7' }).typical.vat), Math.round(344_000 * 0.07));
  // Самозанятый и «без НДС» — без налога сверху.
  assert.equal(totals(sections, { ...opts, taxMode: 'npd' }).typical.total, 344_000);
  assert.equal(totals(sections, { ...opts, taxMode: 'none', vat: true }).typical.vat, 0); // an explicit mode wins over the old flag
  // Clean options keep the old pair for old apps.
  assert.deepEqual(taxOptions({ vat: true }), { taxMode: 'vat_on_top', vat: true, vatPct: 22 });
  assert.deepEqual(taxOptions({ taxMode: 'usn7' }), { taxMode: 'usn7', vat: true, vatPct: 7 });
  assert.deepEqual(taxOptions({ taxMode: 'vatIncluded22' }), { taxMode: 'vat_included', vat: false, vatPct: 22 });
  assert.deepEqual(taxOptions({}), { taxMode: 'none', vat: false, vatPct: 22 });
});

test('whole job (old apps, no quote): triage, a doubtful sheet read twice, the patch, norms, prices, audit additions, totals', async () => {
  const { config } = await import('../src/config.js');
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'smeta-'));
  const smeta = await import('../src/smeta.js');
  const calls = [];
  let mergeTable = '';
  smeta.setAgents({
    json: async ({ name, messages, system }) => {
      calls.push(name);
      if (name === 'triage') return { pages: [{ sheet: 1, kind: 'drawing', useful: true, positions: 8 }] };
      // The first reader computed the walls from dimensions with an assumption — the second one re-reads the sheet.
      if (name === 'vor') {
        const second = system.includes('второй, независимый');
        return { object: 'Дом', facts: ['стены 300 мм'], items: [{ section: 'Стены', name: 'Кладка стен из газобетона', unit: 'м²', quantity: second ? 104 : 100, formula: '(10+10)×2×2,5', source: 'АР‑3', sheet: 1, how: 'dims', confidence: 'medium' }] };
      }
      if (name === 'vor_patch') {
        mergeTable = messages[0].text;
        return { object: { name: 'Дом 10×10' }, fixes: [{ id: 'r1', name: 'Кладка газобетон D500 300 мм', quantity: 100, basis: 'АР‑3: пересчитано по осям' }], assumptions: [], discrepancies: ['Кладка: 100 и 104 м² — взято 100 по осям'] };
      }
      if (name === 'norms') {
        const ids = [...messages[0].text.matchAll(/"id":"([^"]+)"/g)].map((m) => m[1]);
        return { works: ids.map((id) => ({ id, laborName: 'Кладка газобетона', materials: [{ name: 'Блок газобетон D500 600×300×250', unit: 'м³', norm: 0.3, waste: 5 }], machines: [] })) };
      }
      if (name === 'price_audit') return { flags: [] };
      if (name === 'logistics') return { machines: [{ name: 'Автокран 25 т', unit: 'смена', quantity: 1, trips: 1, basis: 'монтаж перемычек' }], deliveries: [{ name: 'Доставка блоков манипулятором', unit: 'рейс', quantity: 1.2, basis: '31 м³ блоков' }], crewTools: ['вибратор'] };
      if (name === 'audit') return { verdict: 'Не хватает перемычек', issues: [{ severity: 'warning', text: 'Нет перемычек' }], additions: [{ kind: 'work', section: 'Стены', name: 'Монтаж перемычек', unit: 'шт', quantity: 6, basis: 'проёмы АР‑5' }, { kind: 'material', section: 'Стены', name: 'Пескобетон', unit: 'мешок', quantity: 12 }] };
      throw new Error(name);
    },
    prices: async ({ items }) => ({ items: items.map((it) => (it.kind === 'work' ? { typical: 1000, low: 800, high: 1500 } : { typical: 7000, low: 6500, high: 8000 })) }),
  });
  const input = smeta.cleanInput({ title: 'Дом', city: 'Сочи', docs: [{ name: 'АР.pdf', kind: 'ar', pages: [{ image: 'x'.repeat(200), text: 'план' }] }], options: { vat: false } });
  const job = { id: 'test', status: 'running' };
  await smeta.run(job, input);
  assert.equal(job.status, 'done', job.error);
  assert.equal(calls.filter((c) => c === 'triage').length, 1); // old apps: the sheets are sorted inside the paid job
  assert.equal(calls.filter((c) => c === 'vor').length, 2); // a doubtful sheet: the second reader (SMETA_SECOND_READ=off — one)
  assert.match(mergeTable, /r1\tСтены\tКладка стен из газобетона\tм²\t100\t104\t/); // A and B side by side
  assert.equal(calls.filter((c) => c === 'logistics').length, 1); // the rental plan once, after the audit
  assert.equal(job.cost.calls, 0); // mocks report no price
  const r = job.result;
  const walls = r.sections.find((s) => s.title === 'Стены');
  assert.equal(walls.items.length, 2);
  assert.equal(walls.items[0].name, 'Кладка газобетон D500 300 мм');
  assert.equal(walls.items[0].quantity, 100);
  assert.equal(walls.items[0].materials[0].quantity, 31.5);
  assert.equal(Math.round(walls.works.typical), 100 * 1000 + 6 * 1000);
  assert.equal(Math.round(walls.materials.typical), Math.round((31.5 + 1.89) * 7000)); // the added lintels use blocks too in this mock
  assert.equal(r.audit.added, 1);
  assert.ok(r.discrepancies.some((d) => d.includes('100 и 104')));
  // Rental plan: machines and delivery trips are their own lines; no percent of materials by default.
  const plan = r.sections.find((x) => x.title === 'Техника и доставка');
  assert.equal(plan.items.length, 2);
  assert.equal(plan.items[1].quantity, 2); // trips are whole
  assert.equal(Math.round(r.totals.typical.machines), 1000);
  assert.equal(Math.round(r.totals.typical.delivery), 2 * 1000);
  assert.equal(r.options.deliveryMode, 'lines');
  assert.ok(r.assumptions.some((a) => a.includes('вибратор')));
  assert.ok(r.totals.typical.total > r.totals.typical.subtotal - 1);
  smeta.setAgents();
});

test('xlsx: sheets become tab-separated text (shared, inline and rich strings, numbers, gaps)', async () => {
  const { xlsxToText } = await import('../src/xlsx.js');
  const text = xlsxToText(fs.readFileSync(new URL('./fixture.xlsx.b64', import.meta.url), 'utf8'));
  assert.equal(text, '## Смета\nНаименование\t\tКол-во\nБетон B25 & доставка\tм³\t12.5');
});

test('price auditor: a doubtful price is searched again; if the market still disagrees, the expert price is used and marked', async () => {
  const smeta = await import('../src/smeta.js');
  const searches = [];
  smeta.setAgents({
    json: async () => ({ flags: [
      { ref: 'w:1', problem: 'цена за весь объём, а не за м³', low: 4000, typical: 5000, high: 6500 },
      { ref: 'm:0', problem: 'нет цены', low: 6000, typical: 7000, high: 8000 },
    ] }),
    prices: async ({ items }, opts) => { searches.push({ items, opts }); return { items: [{ typical: 5200, low: 4800, high: 6000, sources: [{ title: 'x', url: 'https://x.ru' }] }, { missing: true }] }; },
  });
  const p = (typical, missing = false) => ({ low: typical, typical, high: typical, example: '', sources: [], missing });
  const priced = {
    works: [{ id: '1', name: 'Бетонирование', laborName: 'Бетонирование', unit: 'м³', quantity: 10, price: p(52000) }],
    materials: [{ key: 'b', name: 'Бетон B25', unit: 'м³', quantity: 10, price: p(0, true) }],
    machines: [],
  };
  const r = await smeta.verifyPrices(priced, { city: 'Сочи' });
  assert.equal(r.flagged, 2);
  assert.equal(searches[0].opts.cacheTag, 's:'); // the precise search with its own cache
  assert.equal(searches[0].items[0].hint, 'цена за весь объём, а не за м³');
  assert.equal(priced.works[0].price.typical, 5200);
  assert.equal(priced.works[0].price.rechecked, true);
  assert.equal(priced.materials[0].price.typical, 7000);
  assert.equal(priced.materials[0].price.estimated, true);
  smeta.setAgents();
});

test('empty AI balance: the job stops instead of empty lines, and the same documents continue from the prices', async () => {
  const { config } = await import('../src/config.js');
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'smeta-'));
  const smeta = await import('../src/smeta.js');
  const { outOfFunds } = await import('../src/util.js');
  const calls = [];
  let broke = true;
  smeta.setAgents({
    json: async ({ name, messages }) => {
      calls.push(name);
      if (name === 'triage') return { pages: [{ sheet: 1, kind: 'drawing', useful: true, positions: 5 }] };
      if (name === 'vor') return { object: 'Дом', facts: [], items: [{ section: 'Стены', name: 'Кладка', unit: 'м²', quantity: 100, how: 'table', confidence: 'high' }] };
      if (name === 'vor_patch') return { object: { name: 'Дом' } };
      if (name === 'norms') return { works: [{ id: '1.1', laborName: 'Кладка', materials: [{ name: 'Блок', unit: 'м³', norm: 0.3, waste: 0 }], machines: [] }] };
      if (name === 'price_audit') return { flags: [] };
      if (name === 'audit') return { verdict: 'ок', issues: [], additions: [] };
      throw new Error(name);
    },
    prices: async ({ items }) => {
      if (broke) throw outOfFunds();
      return { items: items.map(() => ({ typical: 100, low: 90, high: 120, sources: [{ title: 'x', url: 'https://x.ru' }] })) };
    },
  });
  const body = { title: 'Дом', city: 'Сочи', docs: [{ name: 'АР.pdf', kind: 'ar', pages: [{ image: 'y'.repeat(200), text: 'план' }] }] };
  const first = { id: 'broke', status: 'running' };
  await smeta.run(first, smeta.cleanInput(body));
  assert.equal(first.status, 'failed');
  assert.match(first.error, /без баланса/);
  assert.equal(first.result, undefined);
  broke = false;
  calls.length = 0;
  const second = { id: 'again', status: 'running' };
  await smeta.run(second, smeta.cleanInput(body));
  assert.equal(second.status, 'done', second.error);
  assert.deepEqual(calls.filter((c) => ['triage', 'vor', 'vor_patch', 'norms'].includes(c)), []); // read once, not paid again
  assert.equal(second.result.unpriced, 0);
  smeta.setAgents();
});

test('price auditor: a price without a link is searched again and stays marked as an estimate if nothing better is found', async () => {
  const smeta = await import('../src/smeta.js');
  const searches = [];
  smeta.setAgents({
    json: async () => ({ flags: [] }),
    prices: async ({ items }) => { searches.push(items); return { items: items.map(() => ({ missing: true })) }; },
  });
  const priced = {
    works: [],
    materials: [{ key: 'p', name: 'Плёнка', unit: 'м²', quantity: 10, price: { low: 30, typical: 40, high: 50, example: '', sources: [], missing: false } }],
    machines: [],
  };
  const r = await smeta.verifyPrices(priced, { city: 'Сочи' });
  assert.equal(r.flagged, 1);
  assert.match(searches[0][0].hint, /ссылк/);
  assert.equal(priced.materials[0].price.typical, 40);
  assert.equal(priced.materials[0].price.estimated, true);
  smeta.setAgents();
});

test('totals: delivery as a percent only when chosen; trips otherwise', async () => {
  const { totals } = await import('../src/smeta.js');
  const p = (x) => ({ low: x, typical: x, high: x });
  const sections = [{ works: p(100_000), materials: p(200_000), machines: p(0) }];
  const extra = { machines: p(30_000), delivery: p(12_000) };
  assert.equal(totals(sections, { deliveryMode: 'lines', deliveryPct: 0, contingencyPct: 0 }, extra).typical.delivery, 12_000);
  assert.equal(totals(sections, { deliveryMode: 'percent', deliveryPct: 5, contingencyPct: 0 }, { machines: p(30_000), delivery: p(0) }).typical.delivery, 10_000);
  assert.equal(totals(sections, { deliveryMode: 'lines', contingencyPct: 0 }, extra).typical.machines, 30_000);
});

test('поиск цен или нормы не ответили ни разу — смета останавливается, а не выдаётся с пустыми строками', async () => {
  const { config } = await import('../src/config.js');
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'smeta-silent-'));
  const smeta = await import('../src/smeta.js');
  let noNorms = true;
  smeta.setAgents({
    json: async ({ name, messages }) => {
      if (name === 'vor') return { items: [{ section: 'Полы', name: 'Стяжка', unit: 'м²', quantity: 20, how: 'table', confidence: 'high' }] };
      if (name === 'vor_patch') return {};
      if (name === 'norms' && !noNorms) return { works: [...messages[0].text.matchAll(/"id":"([^"]+)"/g)].map((m) => ({ id: m[1], laborName: 'Стяжка', materials: [], machines: [] })) };
      throw new Error('занят');
    },
    prices: async () => { throw new Error('занят'); },
  });
  const run = async () => {
    const job = { id: 'silent', status: 'running' };
    await smeta.run(job, smeta.cleanInput({ city: 'Сочи', text: 'Стяжка\t20\tм²' }));
    return job;
  };
  const first = await run();
  assert.equal(first.status, 'failed');
  assert.match(first.error, /без материалов/);
  noNorms = false;
  const second = await run();
  assert.equal(second.status, 'failed');
  assert.match(second.error, /Объёмы сохранены/);
  smeta.setAgents();
});
