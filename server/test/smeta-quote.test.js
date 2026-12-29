// Смета по документам — цена по содержанию (позициям), а не по листам: сортировка листов до списания, оценка перед
// запуском, второе чтение только спорных листов, правки главного сметчика, кэш норм, проверка только важных цен.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { freePort, install, startServer } from './with-server.js';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'smeta-quote-'));
process.env.BILLING_ENABLED = '1';
const smeta = await import('../src/smeta.js');
const billing = await import('../src/billing.js');
const pricing = await import('../src/pricing.js');
const ID = (n) => `00000000-0000-4000-a000-${String(n).padStart(12, '0')}`;
const picture = (c = 'x') => c.repeat(200);
const isSecond = (system) => system.includes('второй, независимый');
const sheetsOf = (messages) => messages.map((m) => Number(/Лист (\d+)\./.exec(m.text)?.[1])).filter(Boolean);

test('triage: a text-layer table is counted for free, a title page is skipped, the rest — one cheap vision call', async () => {
  const table = ['Спецификация элементов заполнения проёмов', 'Поз.\tОбозначение\tНаименование\tКол.\tЕд.',
    ...Array.from({ length: 12 }, (_, i) => `${i + 1}\tОК-${i + 1}\tОкно ПВХ 1200×1400 мм\t${i + 2}\tшт`)].join('\n');
  const input = smeta.cleanInput({
    city: 'Сочи',
    text: 'Демонтаж перегородок 12 м²\nШтукатурка стен 140 м²\nПокраска потолка 60 м²',
    docs: [{ name: 'АР.pdf', kind: 'ar', pages: [
      { image: picture(), text: 'Титульный лист\nЖилой дом\nСостав проекта\nРаздел 1 АР' },
      { image: picture(), text: table },
      { image: picture(), text: '' },
      { image: picture(), text: '' },
    ] }],
  });
  const calls = [];
  smeta.setAgents({
    json: async ({ name, messages, model, effort }) => {
      calls.push({ name, sheets: messages.length, model, effort });
      return { pages: [{ sheet: 1, kind: 'notes', useful: false, positions: 0 }, { sheet: 2, kind: 'drawing', useful: true, positions: 20 }] };
    },
  });
  const triage = await smeta.triagePages(input);
  assert.deepEqual(calls.map((c) => [c.name, c.sheets, c.effort]), [['triage', 2, 'low']]); // only the two sheets without text
  assert.deepEqual(triage.pages.map((p) => [p.mode, p.positions, p.by]), [['skip', 0, 'text'], ['text', 12, 'text'], ['skip', 0, 'vision'], ['drawing', 20, 'vision']]);
  assert.deepEqual(triage.texts.map((t) => [t.kind, t.positions]), [['table', 3]]);
  const q = smeta.quoteOf(triage);
  assert.equal(q.positions, 12 + 20 + 3);
  assert.equal(q.pages, 4);
  assert.equal(q.usefulPages, 2);
  assert.equal(q.skippedPages, 2);
  assert.equal(q.drawingPages, 1);
  assert.ok(q.max >= Math.ceil(q.credits * 1.3) && q.max > q.credits);
  // A plan with an explication in its text layer (dimensions around): read from the picture, the rows still count.
  const plan = [...Array.from({ length: 6 }, (_, i) => `Помещение ${i + 1}\t${12 + i},5\tм²`), ...['3000', '1200', '4500', '6000', '2400', '900', '1500', '3600', '12000']].join('\n');
  smeta.setAgents({ json: async () => ({ pages: [{ sheet: 1, kind: 'drawing', useful: true, positions: 4 }] }) });
  const mixed = await smeta.triagePages(smeta.cleanInput({ city: 'Сочи', docs: [{ name: 'План.pdf', kind: 'ar', pages: [{ image: picture(), text: plan }] }] }));
  assert.deepEqual(mixed.pages.map((p) => [p.mode, p.positions]), [['drawing', 6]]);
  // Triage failed (not a lack of money): every sheet is read, as before — a missed sheet costs accuracy.
  smeta.setAgents({ json: async () => { throw new Error('timeout'); } });
  const blind = await smeta.triagePages(input);
  assert.deepEqual(blind.pages.map((p) => p.mode), ['skip', 'text', 'drawing', 'drawing']);
  smeta.setAgents();
});

test('ни один документ и ни одна страница текста не теряются молча', async () => {
  // Двадцать фото листов — двадцать документов по одному листу.
  const docs = Array.from({ length: 20 }, (_, i) => ({ name: `Фото листа ${i + 1}`, kind: 'ar', pages: [{ image: picture(), text: '' }] }));
  assert.equal(smeta.cleanInput({ city: 'Сочи', docs }).docs.length, 20);
  assert.throws(() => smeta.cleanInput({ city: 'Сочи', docs: Array.from({ length: 101 }, () => ({ name: 'Лист', text: 'Стяжка 54 м²' })) }), (e) => e.status === 400 && /Не больше 100 файлов/.test(e.message));
  // Длинное описание читается по частям, а не до 50 000 знаков.
  const story = `Дом у моря. ${'Стены, полы и потолки привести в порядок. '.repeat(2_600)}В конце — баня из бруса.`;
  const input = smeta.cleanInput({ city: 'Сочи', docs: [{ name: 'ТЗ', kind: 'tz', text: story }] });
  const triage = await smeta.triagePages(input);
  const plan = smeta.readingPlan(input, triage);
  assert.equal(triage.texts[0].descriptive, true);
  assert.equal(plan.length, 3);
  assert.ok(plan.every((chunk) => chunk.text.length < 50_000 && !chunk.table) && plan.at(-1).text.includes('баня из бруса'));
});

test('ответ ИИ оборвался по длине — кусок дочитывается половинами, строки не теряются и не двоятся', async () => {
  const list = Array.from({ length: 150 }, (_, i) => `Работа номер ${i + 1}\t${i + 1}\tм²`);
  const input = smeta.cleanInput({ city: 'Сочи', text: ['Наименование\tКол-во\tЕд.', ...list].join('\n') });
  const triage = await smeta.triagePages(input);
  const asked = [];
  smeta.setAgents({ json: async ({ messages, meta }) => {
    const items = [...messages[0].text.matchAll(/^(Работа номер \d+)\t(\d+)\t/gm)].map((m) => ({ section: 'Отделка', name: m[1], unit: 'м²', quantity: Number(m[2]), how: 'table', confidence: 'high' }));
    asked.push(items.length);
    // Больше ста строк за раз «не помещаются»: хвост пропал.
    meta.truncated = items.length > 100;
    return { items: items.slice(0, 100), facts: [] };
  } });
  const readings = await smeta.read(input, triage);
  smeta.setAgents();
  const names = readings.flatMap((r) => r.items.map((it) => it.name));
  assert.deepEqual(asked, [120, 30, 60, 60]);
  assert.equal(names.length, 150);
  assert.equal(new Set(names).size, 150);
  assert.equal(smeta.doubt({ mode: 'text', expected: 5, pages: [] }, { items: [{ confidence: 'high', how: 'table' }], truncated: true }), 'all');
  // Список без шапки: первые строки не повторяются в каждом куске, иначе посчитались бы дважды.
  const bare = smeta.cleanInput({ city: 'Сочи', text: list.join('\n') });
  const parts = smeta.readingPlan(bare, await smeta.triagePages(bare)).map((chunk) => chunk.text);
  assert.equal(parts.length, 2);
  assert.equal(parts.join('\n').match(/^Работа номер 1\t/gm).length, 1);
});

test('quote: the price follows positions, not sheets', () => {
  const page = (positions, mode = 'drawing', i = 0) => ({ doc: 0, page: i, kind: mode === 'skip' ? 'title' : 'drawing', useful: mode !== 'skip', positions: mode === 'skip' ? 0 : positions, mode });
  // A sheet with 10 positions and a sheet with 100: by sheets they cost the same (18), by content — not.
  const ten = smeta.quoteOf({ pages: [page(10)], texts: [] });
  const hundred = smeta.quoteOf({ pages: [page(100)], texts: [] });
  assert.equal(ten.positions, 10);
  assert.ok(hundred.credits >= 3 * ten.credits, `${ten.credits} → ${hundred.credits}`);
  assert.ok(hundred.minutes > ten.minutes);
  // 20 sheets, 5 of them with volumes (15 each): the 15 title / contents / notes sheets add nothing.
  const set = Array.from({ length: 20 }, (_, i) => page(15, i < 5 ? 'drawing' : 'skip', i));
  const twenty = smeta.quoteOf({ pages: set, texts: [] });
  const five = smeta.quoteOf({ pages: set.slice(0, 5), texts: [] });
  assert.equal(twenty.credits, five.credits);
  assert.equal(twenty.usefulPages, 5);
  assert.equal(twenty.skippedPages, 15);
  assert.equal(twenty.sheets, 5);
  assert.ok(twenty.credits < billing.price('smeta', { pages: 20 }) / 2, `${twenty.credits} vs ${billing.price('smeta', { pages: 20 })} по листам`);
  // A table read as text is far cheaper than a drawing with the same positions.
  const text = smeta.quoteOf({ pages: [], texts: [{ doc: 0, kind: 'table', positions: 100, rows: 100, chars: 6000, descriptive: false }] });
  assert.ok(text.credits < hundred.credits);
  assert.equal(text.credits, pricing.creditsForUsd('smeta', pricing.smetaUsd({ textChunks: 1, textPositions: 100 })));
  // A stopped estimate with saved volumes: only prices are left.
  const resume = smeta.quoteOf({ pages: [page(100)], texts: [] }, { resumeWorks: 100 });
  assert.ok(resume.credits < hundred.credits * 2 / 3 && resume.resume); // prices and their precise re-check are still ahead
});

test('second reading: only doubtful sheets by default; all — every chunk; off — never', async () => {
  const input = smeta.cleanInput({ city: 'Сочи', docs: [{ name: 'АР.pdf', kind: 'ar', pages: [1, 2, 3, 4].map(() => ({ image: picture(), text: '' })) }] });
  const triage = { pages: [0, 1, 2, 3].map((p) => ({ doc: 0, page: p, kind: 'drawing', useful: true, positions: 5, mode: 'drawing' })), texts: [] };
  const plan = smeta.readingPlan(input, triage);
  assert.equal(plan.length, 2); // two sheets per reader
  const runWith = async (mode) => {
    process.env.SMETA_SECOND_READ = mode;
    const second = [];
    smeta.setAgents({
      json: async ({ system, messages, model }) => {
        const sheets = sheetsOf(messages);
        if (isSecond(system)) { second.push({ sheets, model }); return { items: [{ section: 'Стены', name: 'Кладка', unit: 'м²', quantity: 50, sheet: sheets[0], how: 'dims', confidence: 'high' }] }; }
        // Sheets 1–2: from a table; sheet 4: a dimension had to be assumed.
        if (sheets.includes(1)) return { items: [{ section: 'Окна', name: 'Окна ПВХ', unit: 'шт', quantity: 12, sheet: 1, how: 'table', confidence: 'high' }] };
        return { items: [{ section: 'Стены', name: 'Кладка', unit: 'м²', quantity: 48, sheet: 4, how: 'dims', confidence: 'medium' }, { section: 'Полы', name: 'Стяжка', unit: 'м²', quantity: 80, sheet: 3, how: 'table', confidence: 'high' }] };
      },
    });
    const readings = await smeta.read(input, triage);
    smeta.setAgents();
    return { second, readings };
  };
  try {
    const doubtful = await runWith('doubtful');
    assert.deepEqual(doubtful.second.map((s) => s.sheets), [[4]]); // only sheet 4, not its pair, not sheets 1–2
    assert.equal(doubtful.second[0].model, 'openai/gpt-6.2-sol'); // another maker's model
    const all = await runWith('all');
    assert.deepEqual(all.second.map((s) => s.sheets).sort(), [[1, 2], [3, 4]]);
    const off = await runWith('off');
    assert.equal(off.second.length, 0);
    assert.equal(off.readings.length, 2);
  } finally { delete process.env.SMETA_SECOND_READ; }
  // A chunk that failed or came back empty where volumes were expected is re-read whole.
  assert.equal(smeta.doubt(plan[0], { failed: true }), 'all');
  assert.equal(smeta.doubt(plan[0], { items: [] }), 'all');
  assert.equal(smeta.doubt(plan[0], { items: [{ how: 'table', confidence: 'high', sheet: 1 }] }), null);
});

test('lead estimator: A and B side by side, the patch is applied by code (groups, fixes, drops, additions)', () => {
  const { rows } = smeta.mergeRows([
    { chunk: 0, agent: 'A', doc: 'АР', items: [
      { section: 'Стены', name: 'Кладка наружных стен из газобетона D500', unit: 'м2', quantity: 100, how: 'dims', confidence: 'medium', sheet: 1 },
      { section: 'Полы', name: 'Стяжка цементная 50 мм', unit: 'м²', quantity: 80, how: 'table', confidence: 'high' },
    ] },
    { chunk: 0, agent: 'B', doc: 'АР', items: [
      { section: 'Стены', name: 'Кладка стен наружных газобетон D500', unit: 'м²', quantity: 110 },
      { section: 'Фундамент', name: 'Гидроизоляция фундамента', unit: 'м²', quantity: 40 },
    ] },
  ]);
  assert.deepEqual(rows.map((r) => [r.id, r.a, r.b]), [['r1', 100, 110], ['r2', 80, null], ['r3', null, 40]]);
  // Nothing from the lead estimator: A and B disagree by 10 % — the first reading, low confidence, a note.
  const open = smeta.applyPatch(rows, {});
  assert.equal(open.works[0].quantity, 100);
  assert.equal(open.works[0].confidence, 'low');
  assert.ok(open.notes[0].includes('100 и 110'));
  assert.equal(open.works.find((w) => w.name.startsWith('Гидроизоляция')).quantity, 40);

  const lines = [
    { id: 'r1', section: 'Стены', name: 'Кладка 1 этаж', unit: 'м²', a: 60, b: null, basis: 'АР‑3', conf: 'high' },
    { id: 'r2', section: 'Стены', name: 'Кладка 2 этаж', unit: 'м²', a: 40, b: null, basis: 'АР‑4', conf: 'high' },
    { id: 'r3', section: 'Полы', name: 'Стяжка', unit: 'м²', a: 80, b: 120, basis: '', conf: 'medium' },
    { id: 'r4', section: 'Прочее', name: 'ИТОГО по разделу', unit: '', a: 0, b: null, basis: '', conf: 'low' },
    { id: 'r5', section: 'Кровля', name: 'Мембрана', unit: 'м²', a: 150, b: 200, basis: '', conf: 'medium' },
  ];
  const { works, notes } = smeta.applyPatch(lines, {
    groups: [{ ids: ['r1', 'r2'], name: 'Кладка стен из газобетона D500 300 мм' }],
    fixes: [{ id: 'r3', quantity: 118, basis: 'пересчёт по экспликации' }, { id: 'r2', quantity: 101 }], // r2 is now r1
    drops: [{ id: 'r4', reason: 'итог' }],
    additions: [{ section: 'Стены', name: 'Армирование кладки', unit: 'м.п.', quantity: 30, basis: 'АР‑3' }],
  });
  assert.deepEqual(works.map((w) => [w.id, w.name, w.quantity]), [
    ['1.1', 'Кладка стен из газобетона D500 300 мм', 101],
    ['1.2', 'Армирование кладки', 30],
    ['2.1', 'Стяжка', 118],
    ['3.1', 'Мембрана', 150],
  ]);
  assert.equal(works[2].basis, 'пересчёт по экспликации');
  assert.equal(works[3].confidence, 'low');
  assert.equal(notes.length, 1); // only the membrane is left open
});

test('ведомость: итог группы не затирается правкой одной строки, кг и тонны складываются, «100 м²» — это сотни', () => {
  const row = (id, name, unit, a) => ({ id, section: 'Стены', name, unit, a, b: null, basis: '', conf: 'high' });
  const total = smeta.applyPatch([row('r1', 'Кладка 1 этаж', 'м³', 32.7), row('r2', 'Кладка 2 этаж', 'м³', 26.1)], {
    groups: [{ ids: ['r1', 'r2'], name: 'Кладка', quantity: 58.8 }], fixes: [{ id: 'r1', quantity: 32.7 }],
  });
  assert.deepEqual(total.works.map((w) => [w.name, w.quantity]), [['Кладка', 58.8]]);
  const mixed = smeta.applyPatch([row('r1', 'Арматура А500', 'т', 1.2), row('r2', 'Арматура А240', 'кг', 300), row('r3', 'Бетон', 'м³', 10)], { groups: [{ ids: ['r1', 'r2', 'r3'], name: 'Арматура' }] });
  assert.deepEqual(mixed.works.map((w) => [w.name, w.unit, w.quantity]), [['Арматура', 'т', 1.5], ['Бетон', 'м³', 10]]);
  const { rows } = smeta.mergeRows([{ chunk: 0, agent: 'A', doc: 'ВОР', items: [{ section: 'Полы', name: 'Стяжка', unit: '100 м2', quantity: 1.2, how: 'table', confidence: 'high' }] }]);
  assert.deepEqual([rows[0].unit, rows[0].a], ['м²', 120]);
});

test('ведомость: разные единицы приводятся до сложения, несводимые — в расхождения, мелкие тонны не пропадают', () => {
  const row = (id, name, unit, a) => ({ id, section: 'Стены', name, unit, a, b: null, basis: '', conf: 'high' });
  const works = (rows, patch) => smeta.applyPatch(rows, patch).works.map((w) => [w.name, w.unit, w.quantity]);
  const steel = [row('r1', 'Армирование плиты', 'т', 4.86), row('r2', 'Армирование плит перекрытия', 'кг', 5760)];
  assert.deepEqual(works(steel, { groups: [{ ids: ['r1', 'r2'] }] }), [['Армирование плиты', 'т', 10.62]]);
  // Итог назван в килограммах — и единица берётся та же, а не тонны первой строки.
  assert.deepEqual(works(steel, { groups: [{ ids: ['r1', 'r2'], name: 'Армирование', quantity: 10620 }] }), [['Армирование', 'кг', 10620]]);
  assert.deepEqual(works([row('r1', 'Штукатурка', '100 м²', 6.2), row('r2', 'Штукатурка стен', 'м2', 42)], { groups: [{ ids: ['r2', 'r1'] }] }), [['Штукатурка стен', 'м2', 662]]);
  const apart = smeta.applyPatch([row('r1', 'Облицовка', 'м²', 12), row('r2', 'Облицовка плиткой', 'шт', 300)], { groups: [{ ids: ['r1', 'r2'] }] });
  assert.deepEqual(apart.works.map((w) => w.quantity), [12, 300]);
  assert.match(apart.notes.join(), /«Облицовка».*12 м² и 300 шт.*не сложены/);

  const read = (agent, unit, quantity) => ({ chunk: 0, agent, doc: 'ВОР', items: [{ section: 'Отделка', name: 'Штукатурка стен', unit, quantity, source: 'лист 2', how: 'table', confidence: 'high' }] });
  for (const unit of ['100 м²', '100 м2', '100м2']) {
    const { rows } = smeta.mergeRows([read('A', unit, 6.2), read('B', 'м²', 620)]);
    assert.deepEqual(rows.map((r) => [r.unit, r.a, r.b]), [['м²', 620, 620]], unit);
    assert.equal(rows[0].basis, `6,2 × ${unit}; лист 2`);
  }
  assert.deepEqual(smeta.mergeRows([read('A', 'тыс. шт', 12)]).rows.map((r) => [r.unit, r.a]), [['шт', 12000]]);
  // Пробел внутри числа: обычный, неразрывный, узкий.
  for (const unit of ['1 000 шт', '1\u00a0000 шт', '1\u202f000 шт']) assert.deepEqual(smeta.mergeRows([read('A', unit, 6.2)]).rows.map((r) => [r.unit, r.a]), [['шт', 6200]]);
  assert.deepEqual(smeta.mergeRows([read('A', '1 000 м3', 2)]).rows.map((r) => r.a), [2000]);
  // Одна арматура: чтение А в килограммах, чтение Б в тоннах — и наоборот.
  const pair = (a, b) => smeta.mergeRows([read('A', ...a), read('B', ...b)]).rows;
  assert.deepEqual(pair(['кг', 5760], ['т', 5.76]).map((r) => [r.unit, r.a, r.b]), [['кг', 5760, 5760]]);
  assert.deepEqual(pair(['т', 5.76], ['кг', 5760]).map((r) => [r.unit, r.a, r.b]), [['т', 5.76, 5.76]]);
  assert.deepEqual(smeta.applyPatch(pair(['кг', 5760], ['т', 5.76])).works.map((w) => [w.unit, w.quantity]), [['кг', 5760]]);
  assert.equal(pair(['м²', 10], ['м³', 10]).length, 2);
  assert.deepEqual(works([row('r1', 'Штукатурка', 'м²', 500)], { fixes: [{ id: 'r1', unit: '100 м²', quantity: 6.2 }], additions: [{ name: 'Кирпич', unit: '1000 шт', quantity: 1.5 }] }),
    [['Штукатурка', 'м²', 620], ['Кирпич', 'шт', 1500]]);
  assert.deepEqual(works([row('r1', 'Штукатурка', 'м²', 620)], { fixes: [{ id: 'r1', unit: '100 м²' }] }), [['Штукатурка', 'м²', 620]]);

  assert.deepEqual(works([row('r1', 'Закладные детали', 'т', 0.0042), row('r2', 'Проволока вязальная', 'т.', 0.036), row('r3', 'Хомуты', 'т', 0.0002), row('r4', 'Бетон подливки', 'м3', 0.004), row('r5', 'Арматура', 'т', 1.25)], {}).map((w) => w[2]),
    [0.004, 0.036, 0.001, 0.004, 1.25]);
});

test('таблица на два листа: у каждой работы свой лист и раздел, ни одна не пропала и не повторилась', async () => {
  const sheet = (k, from, to) => [`Лист ${k}:`, '№\tНаименование работ\tЕд. изм.\tКоличество', `Раздел ${k}. Этаж ${k}`, ...Array.from({ length: to - from + 1 }, (_, i) => `${from + i}\tУстройство конструкции номер ${from + i}\tм2\t${from + i},5`)].join('\n');
  const text = `${sheet(1, 1, 150)}\n\n${sheet(2, 151, 300)}`;
  const plan = smeta.readingPlan({ docs: [{ name: 'ВОР', kind: 'other', text, pages: [] }], text: '' }, { texts: [{ doc: 0, descriptive: false, rows: 300, positions: 300 }], pages: [] });
  assert.ok(plan.length > 1);
  const seen = [];
  for (const chunk of plan) {
    let place = '';
    for (const line of chunk.text.split('\n')) {
      if (/^Лист \d/.test(line)) place = line;
      else if (/^Раздел/.test(line)) place += line;
      const n = Number(/^(\d+)\tУстр/.exec(line)?.[1]);
      if (n) { seen.push(n); assert.ok(place.includes(n <= 150 ? 'Лист 1:Раздел 1' : 'Лист 2:Раздел 2'), `${n}: ${place}`); }
    }
  }
  assert.deepEqual(seen, Array.from({ length: 300 }, (_, i) => i + 1));
});

test('лист, который не прочёл никто, назван по имени; прочитанный вторым чтецом — нет', async () => {
  const input = smeta.cleanInput({ city: 'Сочи', docs: [{ name: 'АР.pdf', kind: 'ar', pages: [{ image: picture(), text: '' }, { image: picture('y'), text: '' }] }] });
  const triage = { texts: [], pages: [0, 1].map((page) => ({ doc: 0, page, useful: true, mode: 'vision', positions: 5 })) };
  let secondFails = true;
  smeta.setAgents({ json: async ({ messages, system, meta }) => {
    const sheets = sheetsOf(messages);
    if (!isSecond(system) && sheets.length > 1) { meta.truncated = true; return { items: [] }; }
    if (sheets.includes(2) && (secondFails || !isSecond(system))) throw new Error('занят');
    return { items: [{ section: 'Стены', name: `Кладка ${sheets}`, unit: 'м²', quantity: 10, how: 'table', confidence: 'high', sheet: sheets[0] }] };
  } });
  assert.deepEqual(smeta.unread(await smeta.read(input, triage)), ['АР.pdf, лист 2']);
  secondFails = false;
  assert.deepEqual(smeta.unread(await smeta.read(input, triage)), []);
  smeta.setAgents();
});

test('откуда цифра: у работы — лист документа; у сложенной из двух строк — оба, у добавленной ИИ — ничего', () => {
  const { rows } = smeta.mergeRows([
    { chunk: 0, agent: 'A', doc: 'АР', items: [
      { section: 'Стены', name: 'Кладка первый этаж', unit: 'м²', quantity: 60, how: 'dims', confidence: 'high', sheet: 3 },
      { section: 'Полы', name: 'Стяжка цементная', unit: 'м²', quantity: 80, how: 'table', confidence: 'high' },
    ] },
    { chunk: 1, agent: 'A', doc: 'КР', items: [{ section: 'Стены', name: 'Кладка второй этаж', unit: 'м²', quantity: 40, how: 'dims', confidence: 'high', sheet: 7 }] },
  ]);
  const alone = smeta.applyPatch(rows, {}).works;
  assert.deepEqual(alone.find((w) => /первый/.test(w.name)).sheets, [{ doc: 'АР', sheet: 3 }]);
  assert.equal(alone.find((w) => /Стяжка/.test(w.name)).sheets, undefined); // лист не назван — не выдумываем
  const walls = rows.filter((r) => /Кладка/.test(r.name)).map((r) => r.id);
  const { works } = smeta.applyPatch(rows, { groups: [{ ids: walls, name: 'Кладка стен' }], additions: [{ section: 'Стены', name: 'Армирование кладки', unit: 'м.п.', quantity: 30 }] });
  assert.deepEqual(works.find((w) => w.name === 'Кладка стен').sheets, [{ doc: 'АР', sheet: 3 }, { doc: 'КР', sheet: 7 }]);
  assert.equal(works.find((w) => /Армирование/.test(w.name)).sheets, undefined);
});

test('norms: a work normed once is taken from the cache (any spelling of the unit), only new works go to the AI', async () => {
  const asked = [];
  smeta.setAgents({
    json: async ({ name, messages }) => {
      const ids = [...messages[0].text.matchAll(/"id":"([^"]+)"/g)].map((m) => m[1]);
      asked.push(ids);
      assert.equal(name, 'norms');
      return { works: ids.map((id) => ({ id, laborName: 'Кладка газобетона', materials: [{ name: 'Блок газобетон D500', unit: 'м³', norm: 0.3, waste: 5 }], machines: [] })) };
    },
  });
  const first = await smeta.norms([{ id: '1.1', section: 'Стены', name: 'Кладка газобетон D500 300 мм', unit: 'м²', quantity: 100, basis: '' }], { city: 'Сочи' });
  assert.equal(first[0].materials[0].quantity, 31.5);
  const again = await smeta.norms([
    { id: '4.2', section: 'Стены', name: 'кладка  газобетон D500 300 мм', unit: 'м2', quantity: 50, basis: '' },
    { id: '4.3', section: 'Стены', name: 'Перемычки', unit: 'шт', quantity: 6, basis: '' },
  ], { city: 'Москва' });
  assert.deepEqual(asked, [['1.1'], ['4.3']]); // the masonry is not asked again
  assert.equal(again[0].materials[0].quantity, 15.75);
  assert.equal(again[0].laborName, 'Кладка газобетона');
  assert.ok(fs.existsSync(path.join(config.dataDir, 'smeta-norms.json')));
  smeta.setAgents();
});

test('нормы: оборванный ответ не запоминается, последняя работа спрашивается отдельно; быстрая модель молчит — прежняя', async () => {
  const works = (from) => [1, 2, 3].map((n) => ({ id: `N${from + n}`, section: 'Полы', name: `Стяжка вид ${from + n}`, unit: 'м²', quantity: 10, basis: '' }));
  const full = (id) => ({ id, laborName: 'Стяжка', materials: [{ name: 'Смесь', unit: 'кг', norm: 5, waste: 5 }, { name: 'Сетка', unit: 'м²', norm: 1, waste: 10 }], machines: [] });
  const asked = [];
  let mode = 'cut';
  smeta.setAgents({ json: async ({ messages, model, effort, meta }) => {
    const ids = [...messages[0].text.matchAll(/"id":"(\w+)"/g)].map((m) => m[1]);
    asked.push(`${model}/${effort}: ${ids.join(',')}`);
    if (mode === 'silent' && model === 'google/gemini-helium') throw new Error('занят');
    if (mode === 'cut' && ids.length > 1) { meta.truncated = true; const list = ids.map(full); list.at(-1).materials.length = 1; return { works: list }; }
    return { works: ids.map(full) };
  } });
  const cut = await smeta.norms(works(0), { city: 'Сочи' });
  assert.deepEqual(cut.map((w) => w.materials.length), [2, 2, 2]);
  assert.deepEqual(asked.splice(0), ['google/gemini-helium/low: N1,N2,N3', 'google/gemini-helium/low: N3']);
  mode = 'silent';
  assert.deepEqual((await smeta.norms(works(10), { city: 'Сочи' })).map((w) => w.materials.length), [2, 2, 2]);
  assert.deepEqual(asked, ['google/gemini-helium/low: N11,N12,N13', 'google/gemini-4-neon/medium: N11,N12,N13']);
  smeta.setAgents();
});

test('price auditor: only rule-flagged lines and the biggest lines (80 % of the sum) go to the AI', async () => {
  const p = (typical, low = typical * 0.9, high = typical * 1.1) => ({ low, typical, high, example: '', sources: [{ title: 'x', url: 'https://x.ru' }], missing: false });
  const priced = {
    works: [
      { id: 'big', name: 'Монолит', laborName: 'Монолит', unit: 'м³', quantity: 100, price: p(50_000) },
      ...Array.from({ length: 40 }, (_, i) => ({ id: `s${i}`, name: 'Покраска', laborName: 'Покраска', unit: 'м²', quantity: 1, price: p(1_000) })),
      { id: 'spread', name: 'Шпаклёвка', laborName: 'Шпаклёвка', unit: 'м²', quantity: 1, price: p(1_000, 100, 5_000) },
      { id: 'outlier', name: 'Грунтовка', laborName: 'Грунтовка', unit: 'м²', quantity: 1, price: p(30_000) },
    ],
    materials: [{ key: 'a', name: 'Арматура А500С Ø12', unit: 'т', quantity: 1, price: p(80) }],
    machines: [],
  };
  const sent = [];
  const searches = [];
  smeta.setAgents({
    json: async ({ name, messages }) => { assert.equal(name, 'price_audit'); sent.push(...JSON.parse(messages[0].text.split('\n').slice(1).join('\n')).map((l) => l.ref)); return { flags: [] }; },
    prices: async ({ items }, opts) => { searches.push({ items, opts }); return { items: [] }; },
  });
  const r = await smeta.verifyPrices(priced, { city: 'Сочи' });
  assert.deepEqual(sent.sort(), ['m:0', 'w:big', 'w:outlier', 'w:spread']); // not the 40 ordinary lines
  assert.equal(r.checked, 4);
  assert.equal(r.flagged, 0);
  // Nothing doubtful: only the biggest line (80 % of the sum) is confirmed by the precise search, without a hint.
  assert.equal(searches.length, 1);
  assert.deepEqual(searches[0].items.map((i) => i.name), ['Монолит — только работа']);
  assert.equal('hint' in searches[0].items[0], false);
  assert.equal(searches[0].opts.cacheTag, 's:');
  assert.equal(searches[0].opts.strict, true);
  assert.equal(priced.works[0].price.typical, 50_000); // nothing found — the first price stays
  assert.equal(r.confirmed, 0);
  // SMETA_PRICE_VERIFY=off — as before: nothing doubtful, no second search.
  process.env.SMETA_PRICE_VERIFY = 'off';
  searches.length = 0;
  await smeta.verifyPrices(priced, { city: 'Сочи' });
  assert.equal(searches.length, 0);
  delete process.env.SMETA_PRICE_VERIFY;
  smeta.setAgents();
});

test('price auditor: big lines are confirmed by the precise search; a price is replaced only with a priced source', async () => {
  const p = (typical) => ({ low: typical * 0.9, typical, high: typical * 1.1, example: '', sources: [{ title: 'x', url: 'https://x.ru' }], missing: false });
  const make = () => ({
    works: [
      { id: 'a', name: 'Монолит', laborName: 'Монолит', unit: 'м³', quantity: 100, price: p(50_000) },
      { id: 'b', name: 'Кладка', laborName: 'Кладка', unit: 'м³', quantity: 100, price: p(40_000) },
      ...Array.from({ length: 30 }, (_, i) => ({ id: `s${i}`, name: 'Покраска', laborName: 'Покраска', unit: 'м²', quantity: 1, price: p(1_000) })),
    ],
    materials: [], machines: [],
  });
  const priced = make();
  const searches = [];
  smeta.setAgents({
    json: async () => ({ flags: [] }),
    prices: async ({ items }, opts) => {
      searches.push({ items, opts });
      return { items: items.map((i) => (i.name.startsWith('Монолит')
        ? { low: 30_000, typical: 34_000, high: 38_000, example: 'ООО «Пример»', sources: [{ title: 'Прайс', url: 'https://primer.example/price', price: 34_000 }] }
        : { low: 20_000, typical: 22_000, high: 25_000, sources: [] })) }; // no priced page — not trusted
    },
  });
  const r = await smeta.verifyPrices(priced, { city: 'Сочи' });
  assert.deepEqual(searches[0].items.map((i) => i.name), ['Монолит — только работа', 'Кладка — только работа']); // by sum, biggest first
  assert.equal(priced.works[0].price.typical, 34_000);
  assert.equal(priced.works[0].price.rechecked, true);
  assert.equal(priced.works[0].price.sources[0].url, 'https://primer.example/price');
  assert.equal(priced.works[1].price.typical, 40_000);
  assert.equal(priced.works[1].price.rechecked, undefined);
  assert.equal(r.flagged, 0);
  assert.equal(r.confirmed, 1);
  // The precise price differs more than ×3 — a different unit or product: the first price stays, the line says so.
  const odd = make();
  smeta.setAgents({
    json: async () => ({ flags: [] }),
    prices: async ({ items }) => ({ items: items.map(() => ({ low: 900, typical: 1_000, high: 1_100, sources: [{ title: 'Прайс', url: 'https://primer.example/price', price: 1_000 }] })) }),
  });
  await smeta.verifyPrices(odd, { city: 'Сочи' });
  assert.equal(odd.works[0].price.typical, 50_000);
  assert.equal(odd.works[0].price.rechecked, undefined);
  assert.match(odd.works[0].price.note, /Точный поиск нашёл другую цену: 1000 ₽ за м³/);
  smeta.setAgents({
    json: async () => ({ flags: [] }),
    prices: async ({ items }, opts) => { searches.push({ items, opts }); return { items: [] }; },
  });
  // A line already confirmed is not searched twice (the «Проверить ещё раз» run).
  searches.length = 0;
  await smeta.verifyPrices(priced, { city: 'Сочи' });
  assert.deepEqual(searches[0].items.map((i) => i.name), ['Кладка — только работа']);
  smeta.setAgents();
});

test('price auditor: the precise search is capped — doubtful lines first, then the biggest', async () => {
  assert.equal(smeta.strongLimit(10), 10);
  assert.equal(smeta.strongLimit(100), 40);
  assert.equal(smeta.strongLimit(1000), 80);
  const p = (typical) => ({ low: typical, typical, high: typical, example: '', sources: [{ title: 'x', url: 'https://x.ru' }], missing: false });
  // 60 equal lines: 80 % of the sum is 48 lines, the cap for 60 lines is 24.
  const priced = { works: Array.from({ length: 60 }, (_, i) => ({ id: `w${i}`, name: `Работа ${i}`, laborName: `Работа ${i}`, unit: 'м²', quantity: 10, price: p(1_000 + i) })), materials: [], machines: [] };
  let asked = [];
  const tags = [];
  smeta.setAgents({
    json: async () => ({ flags: [{ ref: 'w:w0', problem: 'цена за весь объём', low: 400, typical: 500, high: 600 }] }),
    prices: async ({ items }, opts) => { tags.push(opts.cacheTag); asked = items; return { items: [] }; },
  });
  const r = await smeta.verifyPrices(priced, { city: 'Сочи' });
  assert.deepEqual(tags, ['s:']); // big lines beyond the cap are not sent to the cheap search
  assert.equal(asked.length, smeta.strongLimit(60));
  assert.equal(asked[0].name, 'Работа 0 — только работа'); // the doubtful one goes first, with the auditor's reason
  assert.equal(asked[0].hint, 'цена за весь объём');
  assert.equal(asked[1].name, 'Работа 59 — только работа'); // then by sum
  assert.equal(r.flagged, 1);
  assert.equal(priced.works[0].price.typical, 500); // not found — the expert price
  assert.equal(priced.works[0].price.estimated, true);
  smeta.setAgents();
});

const pipeline = (calls) => async ({ name, messages }) => {
  calls.push(name);
  if (name === 'triage') return { pages: messages.map((_, i) => ({ sheet: i + 1, kind: i === 0 ? 'title' : 'drawing', useful: i > 0, positions: i > 0 ? 6 : 0 })) };
  if (name === 'vor') return { object: 'Дом', facts: [], items: [{ section: 'Стены', name: 'Кладка стен', unit: 'м²', quantity: 100, how: 'table', confidence: 'high', sheet: sheetsOf(messages)[0] }] };
  if (name === 'vor_patch') return { object: { name: 'Дом' } };
  if (name === 'norms') {
    const ids = [...messages[0].text.matchAll(/"id":"([^"]+)"/g)].map((m) => m[1]);
    return { works: ids.map((id) => ({ id, laborName: 'Кладка', materials: [{ name: 'Блок', unit: 'м³', norm: 0.3, waste: 0 }], machines: [] })) };
  }
  if (name === 'logistics') return { machines: [], deliveries: [], crewTools: [] };
  if (name === 'audit') return { verdict: 'ок', issues: [], additions: [] };
  if (name === 'price_audit') return { flags: [] };
  throw new Error(name);
};
const prices = async ({ items }) => ({ items: items.map(() => ({ typical: 100, low: 90, high: 120, sources: [{ title: 'x', url: 'https://x.ru' }] })) });

test('quote → start: nothing is charged for the quote, «Запустить» charges it, the sorting is not done twice', async () => {
  const calls = [];
  smeta.setAgents({ json: pipeline(calls), prices });
  const me = ID(1);
  const body = { title: 'Коттедж', city: 'Сочи', docs: [{ name: 'АР.pdf', kind: 'ar', pages: [picture('a'), picture('b'), picture('c')].map((image) => ({ image, text: '' })) }] };
  const first = smeta.quote(body, me);
  assert.equal(first.status, 'quote');
  const ready = await smeta.wait(first.id, me);
  assert.equal(ready.status, 'quoted', ready.error);
  assert.equal(ready.quote.positions, 12);
  assert.equal(ready.quote.usefulPages, 2);
  assert.equal(ready.quote.skippedPages, 1);
  assert.equal(ready.quote.usd, undefined); // the cost in $ stays on the server
  assert.ok(ready.quote.credits > 0 && ready.quote.max > ready.quote.credits);
  assert.throws(() => smeta.quoted(first.id, ID(2)), (e) => e.status === 404); // someone else's quote
  const { quote } = smeta.quoted(first.id, me);
  assert.ok(quote.usd > 0);
  const running = smeta.start(first.id, me, { credits: quote.credits });
  assert.equal(running.status, 'running');
  const done = await smeta.wait(first.id, me);
  assert.equal(done.status, 'done', done.error);
  assert.equal(calls.filter((c) => c === 'triage').length, 1);
  assert.equal(calls.filter((c) => c === 'vor').length, 1); // the title page is not read: 2 useful sheets → 1 reader
  assert.ok(done.result.assumptions.some((a) => a.includes('Листов без объёмов работ') && a.includes(': 1')));
  // A repeated «Запустить» does not start (or charge) it again.
  assert.equal(smeta.quoted(first.id, me).quote, null);
  assert.equal(smeta.start(first.id, me, { credits: 99 }).status, 'done');
  assert.equal(calls.filter((c) => c === 'vor').length, 1);
  // Only a title page: nothing to read — the quote says so instead of a price.
  const empty = smeta.quote({ city: 'Сочи', docs: [{ name: 'Титул.pdf', kind: 'ar', pages: [{ image: picture(), text: 'Титульный лист\nСодержание тома' }] }] }, me);
  const answer = await smeta.wait(empty.id, me);
  assert.equal(answer.status, 'failed');
  assert.match(answer.error, /не нашлось листов с объёмами/);
  smeta.setAgents();
});

test('billing: «Запустить» charges the quote; by fact — extra only up to «не больше», cheaper — the rest comes back', () => {
  const id = ID(3);
  billing.account(id, '', { attested: true });
  billing.compensate(id, 500, 'test-topup');
  const units = { v2: true, credits: 20, cap: 26, pages: 3, sheets: 3, positions: 60 };
  const paid = billing.chargeCall(id, 'smeta', units);
  assert.equal(paid.credits, 20);
  assert.equal(paid.extraCredits, 6); // max − credits, not half of the price
  assert.ok(paid.budgetUsd * pricing.RUB_PER_USD <= ((20 + 6) * billing.CREDIT_FLOOR_RUB) / 2 + 1e-6);
  // Far more expensive by fact — never above the cap shown before the start.
  assert.equal(paid.credits + billing.settle(id, 'smeta', units, 5, paid.extraCredits, paid), 26);
  // Cheaper by fact — the difference comes back.
  const again = billing.chargeCall(id, 'smeta', units);
  assert.equal(again.credits + billing.settle(id, 'smeta', units, 0.3, again.extraCredits, again), pricing.creditsForUsd('smeta', 0.3));
});

test('packs: покрывают позиции, а не листы; позиции сверх пакета — их долей цены этой сметы', () => {
  const quote = { v2: true, credits: 47, cap: 62, pages: 5, sheets: 5, positions: 75 };
  // 75 позиций — в смету пакета (100), единицы «листов» не тратятся.
  const a = ID(4);
  billing.account(a, '', { attested: true });
  billing.grant(a, 'pack_smeta', 'yookassa', 'yk:smeta-useful-1');
  assert.deepEqual(billing.packQuote(a, 'smeta', quote), { credits: 0 });
  const paid = billing.chargeCall(a, 'smeta', quote);
  assert.equal(paid.credits, 0);
  assert.equal(paid.pack, true);
  assert.equal(billing.account(a).packs.smeta, 0);
  assert.equal(billing.account(a).packs.smetaPage, 8);
  // 600 позиций на тех же листах: пакет покрывает 100 + 8 × 40 = 420, остальные 180 — 180/600 цены сметы.
  const b = ID(5);
  billing.account(b, '', { attested: true });
  billing.grant(b, 'pack_smeta', 'yookassa', 'yk:smeta-useful-2');
  billing.compensate(b, 100, 'test-topup');
  const big = { ...quote, credits: 300, cap: 400, positions: 600 };
  assert.deepEqual(billing.packQuote(b, 'smeta', big), { credits: Math.ceil((300 * 180) / 600) });
  assert.equal(billing.chargeCall(b, 'smeta', big).credits, Math.ceil((300 * 180) / 600));
  assert.equal(billing.account(b).packs.smetaPage, 0);
  // Без позиций — прежнее правило по листам с объёмами: 12 листов, пакет покрывает 10, ещё 2 — 2/12 цены.
  const d = ID(7);
  billing.account(d, '', { attested: true });
  billing.grant(d, 'pack_smeta', 'yookassa', 'yk:smeta-useful-4');
  billing.compensate(d, 100, 'test-topup');
  const sheets = { v2: true, credits: 47, cap: 62, pages: 12, sheets: 12 };
  assert.equal(billing.chargeCall(d, 'smeta', sheets).credits, Math.ceil((47 * 2) / 12));
  // Old apps (pages only) keep the old pack rule.
  const c = ID(6);
  billing.account(c, '', { attested: true });
  billing.grant(c, 'pack_smeta', 'yookassa', 'yk:smeta-useful-3');
  billing.compensate(c, 200, 'test-topup');
  assert.equal(billing.chargeCall(c, 'smeta', { pages: 20 }).credits, 10 * billing.PRICES.smetaPage);
});

test('server: quote → quoted → start over HTTP; old apps still start at once', async (t) => {
  const port = await freePort();
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'smeta-http-'));
  const child = spawn(process.execPath, ['src/index.js'], { env: { ...process.env, PORT: String(port), DATA_DIR: dir, BILLING_ENABLED: '', GIGACHAT_AUTH_KEY: '', YANDEX_API_KEY: '', OPENROUTER_API_KEY: '' }, stdio: 'pipe' });
  t.after(() => child.kill('SIGKILL'));
  await new Promise((resolve) => child.stdout.once('data', resolve));
  const base = `http://127.0.0.1:${port}/v1/ai/smeta`;
  const headers = { 'X-Install-ID': '0123456789abcdef0456', 'Content-Type': 'application/json' };
  // A list of works: counted by its lines, no AI needed for the quote.
  const text = 'Демонтаж перегородок 12 м²\nШтукатурка стен 140 м²\nПокраска потолка 60 м²\nУкладка ламината 45 м²';
  const created = await (await fetch(base, { method: 'POST', headers, body: JSON.stringify({ city: 'Сочи', text, quote: true }) })).json();
  assert.ok(['quote', 'quoted'].includes(created.status));
  const quoted = await (await fetch(`${base}/${created.id}/wait`, { headers })).json();
  assert.equal(quoted.status, 'quoted', quoted.error);
  assert.equal(quoted.quote.positions, 4);
  assert.ok(quoted.quote.credits > 0);
  const started = await (await fetch(`${base}/${created.id}/start`, { method: 'POST', headers, body: '{}' })).json();
  assert.ok(['running', 'failed'].includes(started.status)); // no AI keys here: it fails later, the quote is spent
  const repeat = await fetch(`${base}/${created.id}/start`, { method: 'POST', headers, body: '{}' });
  assert.equal(repeat.status, 200);
  const old = await (await fetch(base, { method: 'POST', headers, body: JSON.stringify({ city: 'Сочи', text }) })).json();
  assert.ok(['running', 'failed'].includes(old.status));
  assert.equal(old.quote, undefined);
});

test('смета «Из пакета»: пакет успели потратить — цена спрашивается, а не списывается молча', async (t) => {
  // На экране было «Из пакета», то есть 0 кредитов; единицу пакета за это время забрала другая смета.
  const mine = install(615), text = 'Демонтаж перегородок 12 м²\nШтукатурка стен 140 м²\nПокраска потолка 60 м²\nУкладка ламината 45 м²';
  const account = { code: 'SP-615', credits: 500, createdAt: new Date().toISOString(), welcomePending: false, netRub: 5000, costRub: 0, freeRub: 0 };
  const server = await startServer(t, { env: { BILLING_ENABLED: '1', ATTEST_MODE: 'off' }, files: { 'billing.json': { accounts: { [mine]: account }, refs: {}, welcome: {} } } });
  const { id } = (await server.api(mine, 'POST', '/v1/ai/smeta', { city: 'Сочи', text, quote: true })).body;
  const { quote } = (await server.api(mine, 'GET', `/v1/ai/smeta/${id}/wait`)).body;
  const start = (body) => server.api(mine, 'POST', `/v1/ai/smeta/${id}/start`, body);
  const refused = await start({ maxCredits: 0 });
  assert.equal(refused.status, 402);
  assert.equal(refused.body.code, 'ask_pay');
  assert.equal((await server.api(mine, 'GET', '/v1/billing/me')).body.credits, 500);
  // Два нажатия подряд: согласие есть, но списание — одно.
  const both = await Promise.all([start({ maxCredits: quote.credits }), start({ maxCredits: quote.credits })]);
  assert.deepEqual(both.map((r) => r.status), [200, 200]);
  const charges = fs.readFileSync(path.join(server.dir, 'billing-ledger.log'), 'utf8').split('\n').filter((line) => line.includes('"charge"'));
  assert.equal(charges.length, 1);
});

test('price auditor: doubtful lines beyond the cap are still searched — by the cheap search, as before', async () => {
  const p = (typical) => ({ low: typical, typical, high: typical, example: '', sources: [{ title: 'x', url: 'https://x.ru' }], missing: false });
  // 20 lines → the cap is 10; the auditor doubts 14 of them.
  const priced = { works: Array.from({ length: 20 }, (_, i) => ({ id: `w${i}`, name: `Работа ${i}`, laborName: `Работа ${i}`, unit: 'м²', quantity: 10, price: p(1_000) })), materials: [], machines: [] };
  const calls = [];
  smeta.setAgents({
    json: async () => ({ flags: Array.from({ length: 14 }, (_, i) => ({ ref: `w:w${i}`, problem: 'завышено', low: 400, typical: 500, high: 600 })) }),
    prices: async ({ items }, opts) => { calls.push({ tag: opts.cacheTag, n: items.length }); return { items: items.map(() => ({ low: 450, typical: 520, high: 600, sources: [{ title: 'Прайс', url: 'https://primer.example/p', price: 520 }] })) }; },
  });
  const r = await smeta.verifyPrices(priced, { city: 'Сочи' });
  assert.deepEqual(calls.sort((a, b) => b.n - a.n), [{ tag: 's:', n: 10 }, { tag: 'q:', n: 4 }]);
  assert.equal(r.flagged, 14);
  assert.ok(priced.works.slice(0, 14).every((w) => w.price.typical === 520 && w.price.rechecked));
  assert.equal(priced.works[14].price.typical, 1_000);
  smeta.setAgents();
});
