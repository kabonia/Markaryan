// Детали отделки по кадрам скана: проверка кадров (JPEG, до 450 КБ, до 12, без повторов), подсказка и схема,
// приведение ответа ИИ (виды как в приложении, кадры, размеры, рамки, уверенность).
import test from 'node:test';
import assert from 'node:assert/strict';
import * as scan from '../src/scanDetails.js';

const jpeg = (bytes = 3_000) => Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(bytes - 4, 7)]).toString('base64');
const frame = (id, extra = {}) => ({ id, image: jpeg(), ...extra });

test('кадры: от 1 до 12, JPEG до 450 КБ, номера без повторов', () => {
  assert.throws(() => scan.normalize({}), (e) => e.status === 400);
  assert.throws(() => scan.normalize({ frames: [] }), (e) => e.status === 400);
  assert.throws(() => scan.normalize({ frames: Array.from({ length: 13 }, (_, i) => frame(`f${i}`)) }), (e) => e.status === 400 && /12/.test(e.message));
  assert.throws(() => scan.normalize({ frames: [frame('a'), frame('a')] }), (e) => e.status === 400 && /Повторяется/.test(e.message));
  assert.throws(() => scan.normalize({ frames: [{ id: 'a', image: 'abc' }] }), (e) => e.status === 400);
  const png = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47]), Buffer.alloc(3000)]).toString('base64');
  assert.throws(() => scan.normalize({ frames: [{ id: 'a', image: png }] }), (e) => e.status === 400 && /JPEG/.test(e.message));
  assert.throws(() => scan.normalize({ frames: [{ id: 'a', image: `${jpeg().slice(0, 2000)}!!!${jpeg().slice(2000)}` }] }), (e) => e.status === 400);
  assert.throws(() => scan.normalize({ frames: [{ id: 'a', image: jpeg(450 * 1024 + 10) }] }), (e) => e.status === 413);
  // Ровно 450 КБ, с префиксом data: и переносами строк — принимается.
  const big = jpeg(450 * 1024);
  const wrapped = `data:image/jpeg;base64,${big.match(/.{1,76}/g).join('\r\n')}`;
  const ok = scan.normalize({
    frames: [{ id: 'k1', image: wrapped, hint: 'угол у окна' }, frame(''), ...Array.from({ length: 10 }, (_, i) => frame(`n${i}`))],
    room: { name: 'Кухня', ceilingHeight: 2.704, walls: 6 }, language: 'en',
  });
  assert.equal(ok.frames.length, 12);
  assert.equal(ok.frames[0].image, big);
  assert.equal(ok.frames[0].hint, 'угол у окна');
  assert.equal(ok.frames[1].id, 'frame2', 'без номера — по порядку');
  assert.deepEqual(ok.room, { name: 'Кухня', ceilingHeight: 2.7, walls: 6 });
  assert.equal(ok.language, 'en');
  const odd = scan.normalize({ frames: [frame('a')], room: { ceilingHeight: 40, walls: 2.5 } });
  assert.deepEqual(odd.room, { name: '', ceilingHeight: null, walls: null });
});

test('подсказка: каждый кадр с подписью, схема — виды как в приложении и только присланные кадры', () => {
  const input = scan.normalize({ frames: [frame('k1', { hint: 'потолок' }), frame('k2')], room: { name: 'Гостиная', ceilingHeight: 2.75, walls: 4 } });
  const built = scan.prompt(input);
  assert.equal(built.messages.length, 3);
  assert.match(built.messages[0].text, /Комната: Гостиная\. Высота потолка по LiDAR: 2\.75 м\. Стен: 4\. Кадров: 2\./);
  assert.match(built.messages[0].text, /Кадр «k1» — потолок/);
  assert.ok(built.messages[0].image && built.messages[1].image && !built.messages[2].image);
  assert.deepEqual(built.schema.properties.items.items.properties.frame.enum, ['k1', 'k2']);
  assert.deepEqual(built.schema.properties.items.items.properties.kind.enum, scan.KINDS);
  for (const kind of ['box', 'protrusion', 'ledge', 'niche', 'beam', 'crossbar', 'ceilingLevel', 'ceilingBox', 'slopedCeiling', 'cornice', 'arch', 'transom', 'windowSill',
    'step', 'podium', 'threshold', 'skirting', 'molding', 'rail', 'cornerProfile', 'panelJoint', 'tileLedge', 'pipe', 'riser', 'radiator', 'radiatorBox',
    'vent', 'socket', 'lightSwitch', 'spotlight', 'lamp', 'curtainRail', 'other']) assert.ok(scan.KINDS.includes(kind), kind);
  for (const word of ['короба', 'выступы', 'балки', 'поперечины', 'перепады уровня потолка', 'потолочные плинтусы', 'арки', 'фрамуги', 'подоконники', 'ступени',
    'подиумы', 'пороги', 'плинтусы', 'рейки', 'уголки', 'стыки', 'стояки', 'радиаторы', 'вентрешётки', 'розетки', 'выключатели', 'точечные светильники', 'карнизы для штор']) {
    assert.match(built.system.toLowerCase(), new RegExp(word), word);
  }
  assert.match(built.system, /Мебель, технику, декор/);
  assert.doesNotMatch(built.system, /LANGUAGE/);
  assert.match(scan.prompt(scan.normalize({ frames: [frame('a')], language: 'zh' })).system, /LANGUAGE: write "title" and "note" in Simplified Chinese/);
});

test('ответ ИИ: известные кадры и виды, размеры в метрах, рамки 0..1, уверенность 0..1', () => {
  const input = scan.normalize({ frames: [frame('k1'), frame('k2')] });
  const { items } = scan.normalizeItems({
    items: [
      { frame: 'k1', kind: 'box', title: 'Короб в углу у окна', note: 'гипсокартон', count: 1, lengthM: 0, widthM: 0.35, heightM: 2.7, depthM: 0.25, box: [0.1, 0.05, 0.3, 0.95], confidence: 0.86 },
      { frame: 'k2', kind: 'spotlight', title: 'Точечные светильники', note: '', count: 6.4, lengthM: 0, widthM: 0, heightM: 0, depthM: 0, box: [], confidence: 0.7 },
      { frame: 'Кадр 2', kind: 'sofa', title: 'Диван-ступень?', count: 0, box: [600, 100, 200, 900], confidence: 85 },
      { frame: 'k9', kind: 'beam', title: 'Балка', confidence: 0.9 },
      { frame: 'k1', kind: 'beam', title: '   ', confidence: 0.9 },
      { frame: 'k1', kind: 'pipe', title: 'Труба', heightM: 120, widthM: -1, box: [0.5, 0.5, 0.5, 0.9], confidence: 'high' },
    ],
  }, input);
  assert.deepEqual(items[0], { frame: 'k1', kind: 'box', title: 'Короб в углу у окна', note: 'гипсокартон', count: 1, widthM: 0.35, heightM: 2.7, depthM: 0.25, box: [0.1, 0.05, 0.3, 0.95], confidence: 0.86 });
  assert.deepEqual(items[1], { frame: 'k2', kind: 'spotlight', title: 'Точечные светильники', count: 6, confidence: 0.7 });
  assert.deepEqual(items[2], { frame: 'k2', kind: 'other', title: 'Диван-ступень?', count: 1, box: [0.2, 0.1, 0.6, 0.9], confidence: 0.85 });
  assert.deepEqual(items[3], { frame: 'k1', kind: 'pipe', title: 'Труба', count: 1, confidence: 0.5 });
  assert.equal(items.length, 4, 'неизвестный кадр и пустое название выпадают');
  assert.deepEqual(scan.normalizeItems({}, input), { items: [] });
  assert.deepEqual(scan.cleanBox([10, 20, 30, 40]), [0.1, 0.2, 0.3, 0.4], 'рамка в процентах');
  assert.equal(scan.cleanBox([0.1, 0.2, 0.3]), undefined);
});
