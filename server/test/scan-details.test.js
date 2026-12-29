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
  assert.match(built.system, /вывод под свет — провод, патрон или лампочка без люстры — тоже lamp/);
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

test('лидар в паре с ИИ: подсказки на кадрах, правила и схема — только с подсказками, ответ по номерам', () => {
  const box = [0.2, 0.1, 0.5, 0.6];
  const input = scan.normalize({
    frames: [
      frame('k1', {
        hint: 'стены',
        lidar: [
          { id: 'L1', kind: 'arch', size: 'ширина 0,9 м, подъём 0,45 м', box, unsure: true },
          { id: 'L2', kind: 'box', size: 'ширина 0,3 м, глубина 0,25 м', box: [10, 20, 30, 95] },
          { id: 'L2', kind: 'box', box },                       // тот же номер дважды на кадре — один раз
          { id: 'X3', kind: 'beam', box },                      // номер не «L…»
          { id: 'L4', kind: 'sofa', box },                      // неизвестный вид
          { id: 'L5', kind: 'other', box },                     // «другое» лидар не находит
          { id: 'L6', kind: 'beam' },                           // без рамки
          { id: 'L7', kind: 'beam', box: [0.1, 0.1, 0.1, 0.5] }, // пустая рамка
        ],
      }),
      frame('k2', { lidar: [{ id: 'L2', kind: 'box', box: [0.6, 0.2, 0.9, 0.95] }, { id: 'L8', kind: 'step', size: 'высота 0,12 м', box: [0.1, 0.7, 0.9, 0.95] }] }),
      frame('k3', { lidar: 'не список' }),
    ],
  });
  assert.deepEqual(input.frames[0].lidar, [
    { id: 'L1', kind: 'arch', size: 'ширина 0,9 м, подъём 0,45 м', box, unsure: true },
    { id: 'L2', kind: 'box', size: 'ширина 0,3 м, глубина 0,25 м', box: [0.1, 0.2, 0.3, 0.95], unsure: false },
  ]);
  assert.equal(input.frames[1].lidar.length, 2, 'одна находка — на двух кадрах');
  assert.equal(input.frames[2].lidar, undefined);
  assert.deepEqual(scan.lidarIdsOf(input), ['L1', 'L2', 'L8']);
  // Не больше 8 на кадр и 40 разных на запрос.
  const many = (from) => Array.from({ length: 12 }, (_, i) => ({ id: `L${from + i}`, kind: 'box', box }));
  const crowded = scan.normalize({ frames: Array.from({ length: 6 }, (_, f) => frame(`c${f}`, { lidar: many(f * 12) })) });
  assert.ok(crowded.frames.every((f) => (f.lidar || []).length <= scan.MAX_LIDAR_PER_FRAME));
  assert.equal(crowded.frames[5].lidar, undefined, 'сверх 40 разных — без подсказок');
  assert.equal(scan.lidarIdsOf(crowded).length, scan.MAX_LIDAR);

  const built = scan.prompt(input);
  assert.equal(built.messages.length, 4);
  assert.match(built.messages[0].text, /Кадр «k1» — стены\nЛидар на этом кадре: L1 — arch \(лидар не уверен\), ширина 0,9 м, подъём 0,45 м, рамка \[0\.2, 0\.1, 0\.5, 0\.6\]; L2 — box, ширина 0,3 м, глубина 0,25 м, рамка \[0\.1, 0\.2, 0\.3, 0\.95\]\./);
  assert.match(built.messages[1].text, /Лидар на этом кадре: L2 — box, рамка \[0\.6, 0\.2, 0\.9, 0\.95\]; L8 — step, высота 0,12 м/);
  assert.doesNotMatch(built.messages[2].text, /Лидар/);
  assert.ok(built.system.includes(scan.LIDAR_RULES.trim()));
  assert.match(built.system, /rejected/);
  const props = built.schema.properties;
  assert.deepEqual(props.items.items.properties.lidar.enum, ['', 'L1', 'L2', 'L8']);
  assert.deepEqual(props.rejected.items.enum, ['L1', 'L2', 'L8']);
  // Без подсказок — прежние правила и схема (ничего лишнего ИИ не читает и не пишет).
  const plain = scan.prompt(scan.normalize({ frames: [frame('a')] }));
  assert.ok(!plain.system.includes(scan.LIDAR_RULES.trim()));
  assert.equal(plain.schema.properties.rejected, undefined);
  assert.equal(plain.schema.properties.items.items.properties.lidar, undefined);

  const answer = scan.normalizeItems({
    items: [
      { frame: 'k1', kind: 'arch', title: 'Арка в кухню', lidar: 'L1', confidence: 0.9 },
      { frame: 'k2', kind: 'riser', title: 'Стояк в коробе', lidar: 'L2', confidence: 0.8 },
      { frame: 'k1', kind: 'socket', title: 'Розетка', lidar: '', count: 2, confidence: 0.7 },
      { frame: 'k1', kind: 'beam', title: 'Балка', lidar: 'L99', confidence: 0.7 },
    ],
    rejected: ['L8', 'L8', 'L2', 'L42', 7],
  }, input);
  assert.equal(answer.items[0].lidar, 'L1');
  assert.equal(answer.items[1].lidar, 'L2');
  assert.equal(answer.items[2].lidar, undefined);
  assert.equal(answer.items[3].lidar, undefined, 'чужой номер не держится');
  assert.deepEqual(answer.rejected, ['L8'], 'названная деталью и неизвестные — не отвергнуты, повторы — один раз');
  assert.deepEqual(scan.normalizeItems({ items: [] }, input), { items: [], rejected: [] });
});
