import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const sample = (file) => JSON.parse(fs.readFileSync(new URL(`../../cad-worker/tests/${file}`, import.meta.url), 'utf8'));
const plan = sample('plans/two_rooms.json');

async function setup(workerScript) {
  const { config } = await import('../src/config.js');
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'cad-'));
  const work = fs.mkdtempSync(path.join(os.tmpdir(), 'cadw-'));
  if (workerScript) {
    // Поддельный «python»: node-скрипт, который пишет результат, как настоящий cad.run.
    const fake = path.join(work, 'python');
    fs.writeFileSync(fake, `#!/usr/bin/env node\n${workerScript}`);
    fs.chmodSync(fake, 0o755);
    process.env.CAD_WORKER_PYTHON = fake;
  } else process.env.CAD_WORKER_PYTHON = path.join(work, 'missing');
  process.env.CAD_WORKER_DIR = work;
  process.env.CAD_WORKER_SYSTEMD = 'off';
  return import('../src/cad.js');
}

const OK = `const [, , , , plan, out, , formats] = process.argv; const fs = require('fs'); fs.mkdirSync(out, {recursive: true});
process.stderr.write('STAGE 0.5 Пишем\\n'); for (const f of formats.split(',')) fs.writeFileSync(out + '/model.' + f, 'ISO-10303-21;');
fs.writeFileSync(out + '/result.json', JSON.stringify({ cpuSeconds: 1.2, walls: 5 }));
if (JSON.parse(fs.readFileSync(plan, 'utf8')).type === 'canopy') { fs.writeFileSync(out + '/cutting.csv', 'Марка;Деталь');
  fs.writeFileSync(out + '/cutting.json', JSON.stringify({ kg: 461.8, frames: 4, totals: [{ profile: '40x40x2', meters: 52, kg: 124, bars: 9, layout: [[6000]] }] })); }`;

test('cad: plan check — version, walls, sizes', async () => {
  const cad = await setup();
  const s = cad.inspect(plan);
  assert.equal(s.walls, 5);
  assert.equal(s.rooms, 2);
  assert.equal(s.area, 34);
  assert.throws(() => cad.inspect({ ...plan, version: 2 }), /Версия/);
  assert.throws(() => cad.inspect({ version: 1, levels: [{ walls: [], rooms: [] }] }), /нет стен/);
  const broken = structuredClone(plan);
  broken.levels[0].openings[0].wall = 42;
  assert.throws(() => cad.inspect(broken), /проём/);
});

test('cad: plan check refuses before charging every plan the worker predictably fails on', async () => {
  const cad = await setup();
  // Оба образца обработчика проходят.
  assert.equal(cad.inspect(sample('plans/two_rooms.json')).walls, 5);
  assert.equal(cad.inspect(sample('plans/house_3_levels.json')).levels, 3);
  const edit = (change) => { const p = structuredClone(plan); change(p.levels[0]); return p; };
  const cases = [
    [(l) => { delete l.walls; }, /Этаж 1: нет списка стен/],
    [(l) => { l.walls = {}; }, /нет списка стен/],
    [(l) => { l.rooms = {}; }, /неверный список помещений/],
    [(l) => { l.openings = null; }, /неверный список проёмов/],
    [(l) => { l.furniture = 'диван'; }, /неверный список мебели/],
    [(l) => { l.elevation = '0'; }, /отметка этажа/],
    [(l) => { l.elevation = null; }, /отметка этажа/],
    [(l) => { l.slabThickness = 0; }, /толщина перекрытия/],
    [(l) => { l.slabThickness = '0.2'; }, /толщина перекрытия/],
    [(l) => { l.walls[0].thickness = '0.2'; }, /неверная стена/],
    [(l) => { l.walls[1].height = null; }, /неверная стена/],
    [(l) => { l.walls[2] = null; }, /неверная стена/],
    [(l) => { l.walls.push({ start: [1, 1], end: [1.04, 1], thickness: 0.2, height: 2.7 }); }, /стена короче 5 см/],
    [(l) => { l.walls.push({ start: [1, 1], end: [1, 1], thickness: 0.2, height: 2.7 }); }, /стена короче 5 см/],
    [(l) => { l.rooms[0].polygon = [[0, 0], [5, 0], [5, 0], [5, 4], [0, 4]]; }, /«Гостиная» совпадают соседние точки/],
    [(l) => { l.rooms[0].polygon = [[0, 0], [5, 0], [5, 4], [0, 4], [0, 0]]; }, /совпадают соседние точки/], // замыкающая сторона
    [(l) => { l.rooms[0].polygon = [[0, 0], [0.3, 0], [0.3, 0.3]]; }, /«Гостиная» меньше 0,1 м²/],
    [(l) => { l.rooms[0].polygon = [[0, 0], [5, 0], [10, 0]]; }, /меньше 0,1 м²/], // все точки на одной прямой
    [(l) => { l.rooms[0].polygon = [[0, 0], [5, 0]]; }, /неверный контур помещения «Гостиная»/],
    [(l) => { l.rooms[1] = null; }, /неверный контур помещения\./],
    [(l) => { l.rooms[0].ceilingHeight = 0; }, /высота потолка помещения «Гостиная»/],
    [(l) => { l.rooms[0].ceilingHeight = '2.7'; }, /высота потолка/],
    [(l) => { l.openings[0].kind = 'arch'; }, /неизвестный тип проёма/],
    [(l) => { delete l.openings[0].kind; }, /неизвестный тип проёма/],
    [(l) => { l.openings[0] = null; }, /неизвестный тип проёма/],
    [(l) => { l.openings[0].wall = -1; }, /несуществующей стене/],
    [(l) => { l.openings[0].offset = '1.5'; }, /неверный проём/],
    [(l) => { delete l.openings[0].offset; }, /неверный проём/],
    [(l) => { l.openings[0].offset = -0.1; }, /выходит за пределы стены/],
    [(l) => { l.openings[0].offset = 8.6; }, /выходит за пределы стены/], // стена 0 — 8,5 м
    [(l) => { l.openings[2].offset = 4.01; }, /выходит за пределы стены/], // стена 4 — 4 м
    [(l) => { l.openings[0].width = '1.4'; }, /размеры проёма/],
    [(l) => { l.openings[0].height = null; }, /размеры проёма/],
    [(l) => { l.openings[0].elevation = -0.2; }, /проём ниже пола/],
    [(l) => { l.openings[0].elevation = '0.85'; }, /неверный проём/],
    [(l) => { l.furniture[0].width = 0; }, /неверный предмет «Диван»/],
    [(l) => { l.furniture[0].height = -0.5; }, /неверный предмет «Диван»/],
    [(l) => { l.furniture[0].height = '0.85'; }, /неверный предмет/],
    [(l) => { l.furniture[0].rotation = '90'; }, /неверный предмет/],
    [(l) => { l.furniture[0].rotation = null; }, /неверный предмет/],
    [(l) => { l.furniture[0].elevation = '0'; }, /неверный предмет/],
    [(l) => { l.furniture[0] = 7; }, /неверный предмет — /],
  ];
  for (const [change, error] of cases) assert.throws(() => cad.inspect(edit(change)), error, String(change));
  // Пограничные и необязательные значения проходят: проём у самого края стены (и погрешность округления),
  // предмет без высоты, поворота и отметки и с высотой 0 (обработчик берёт 0,8 м), этаж без помещений, проёмов и мебели.
  const edge = edit((l) => {
    l.openings[0].offset = 0; l.openings[1].offset = 8.5 + 1e-9; delete l.openings[2].elevation;
    for (const key of ['height', 'rotation', 'elevation']) delete l.furniture[0][key];
    l.furniture[1].height = 0; l.slabThickness = 0.25; l.elevation = -0.5;
  });
  assert.equal(cad.inspect(edge).openings, 4);
  assert.equal(cad.inspect({ version: 1, levels: [{ walls: plan.levels[0].walls }] }).walls, 5);
  // Сообщение называет этаж.
  const house = sample('plans/house_3_levels.json');
  house.levels[1].walls[3].end = house.levels[1].walls[3].start.slice();
  assert.throws(() => cad.inspect(house), (e) => e.status === 400 && e.message === 'Этаж 2: стена короче 5 см — удалите её или удлините.');
});

test('cad: job runs through the worker, file is served only to its owner', async () => {
  const cad = await setup(OK);
  assert.ok(cad.enabled());
  const job = cad.create({ plan, formats: ['ifc', 'step'], title: 'Квартира' }, 'inst-1', { credits: 3 });
  assert.equal(job.status, 'queued');
  await cad.idle();
  const done = cad.status(job.id, 'inst-1');
  assert.equal(done.status, 'ready', done.message);
  assert.deepEqual(done.files, ['ifc', 'step']);
  const file = cad.filePath(job.id, 'inst-1', 'ifc');
  assert.equal(file.name, 'Квартира.ifc');
  assert.throws(() => cad.status(job.id, 'inst-2'), /не найдена/);
  assert.throws(() => cad.filePath(job.id, 'inst-1', 'dwg'), /не готов/);
});

test('cad: a failed export refunds once and is cleaned up after N days', async () => {
  const cad = await setup(`process.stderr.write('FAIL модель не собралась\\n'); process.exit(2);`);
  const refunds = [];
  cad.setHooks({ refund: (meta) => refunds.push(meta.credits) });
  const job = cad.create({ plan, formats: ['ifc'] }, 'inst-1', { credits: 4 });
  await cad.idle();
  const failed = cad.status(job.id, 'inst-1');
  assert.equal(failed.status, 'failed');
  assert.match(failed.message, /модель не собралась/);
  assert.deepEqual(refunds, [4]);
  cad.cleanup(Date.now() + 8 * 86_400_000);
  assert.throws(() => cad.status(job.id, 'inst-1'), /не найдена/);
});

test('cad: routes — quote is free, job is charged once, refused when the price rose above the shown one', async (t) => {
  const cad = await setup(OK);
  const http = await import('node:http');
  const { readBody, send } = await import('../src/util.js').then((u) => ({ readBody: u.readBody, send: u.send }));
  const charges = [];
  const ctx = {
    installId: 'inst-r', ip: '1.1.1.1', attested: true,
    consume: (kind, installId, ip, units, bk) => { charges.push(bk); return { credits: 0, op: 'op1' }; },
    refund: () => {}, markRefunded: () => {},
    send: send || ((res, code, body) => { res.writeHead(code, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(body)); }),
    readBody: readBody || (async (req) => { let s = ''; for await (const c of req) s += c; return JSON.parse(s); }),
  };
  const server = http.createServer(async (req, res) => {
    try { if (!(await cad.route(req, res, new URL(req.url, 'http://x'), ctx))) ctx.send(res, 404, {}); } catch (e) { ctx.send(res, e.status || 500, { error: e.message }); }
  });
  await new Promise((r) => server.listen(0, r));
  t.after(() => server.close()); // упавшая проверка не должна держать сервер (и весь прогон) открытым
  const base = `http://127.0.0.1:${server.address().port}/v1/ai/cad`;
  const post = (p, body) => fetch(base + p, { method: 'POST', body: JSON.stringify(body) });
  const quote = await (await post('/quote', { plan })).json();
  assert.equal(quote.summary.rooms, 2);
  assert.ok(Number.isInteger(quote.credits));
  assert.deepEqual(charges, []);
  const job = await (await post('/jobs', { plan, formats: ['ifc'], maxCredits: quote.credits })).json();
  assert.deepEqual(charges, ['cadExport']);
  await cad.idle();
  const file = await fetch(`${base}/jobs/${job.id}/model.ifc`);
  assert.equal(file.status, 200);
  assert.match(await file.text(), /ISO-10303-21/);
  const tooCheap = await post('/jobs', { plan, formats: ['ifc'], maxCredits: -1 });
  assert.equal(tooCheap.status, 409);
  assert.deepEqual(charges, ['cadExport']);
});

test('cad: POST jobs with the same requestKey — one charge, the same job; another device — its own job', async (t) => {
  const cad = await setup(OK);
  const { config } = await import('../src/config.js');
  const http = await import('node:http');
  const charges = [];
  const send = (res, code, body) => { res.writeHead(code, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(body)); };
  const ctx = {
    installId: 'inst-k', ip: '1.1.1.1', attested: true, send,
    consume: (kind, installId) => { charges.push(installId); return { credits: 5, op: `op${charges.length}` }; },
    refund: () => {}, markRefunded: () => {},
    readBody: async (req) => { let s = ''; for await (const c of req) s += c; return JSON.parse(s); },
  };
  const server = http.createServer(async (req, res) => {
    try { await cad.route(req, res, new URL(req.url, 'http://x'), ctx); } catch (e) { send(res, e.status || 500, { error: e.message }); }
  });
  await new Promise((r) => server.listen(0, r));
  t.after(() => server.close());
  const url = `http://127.0.0.1:${server.address().port}/v1/ai/cad/jobs`;
  const post = async (body) => { const r = await fetch(url, { method: 'POST', body: JSON.stringify(body) }); return { status: r.status, job: await r.json() }; };
  const key = 'Kx9_job-0001';

  const first = await post({ plan, formats: ['ifc'], title: 'Квартира', requestKey: key });
  assert.equal(first.status, 200);
  const again = await post({ plan, formats: ['ifc'], title: 'Квартира', requestKey: key });
  assert.equal(again.status, 200);
  assert.equal(again.job.id, first.job.id);
  assert.deepEqual(charges, ['inst-k']); // повтор не списывает второй раз
  await cad.idle();
  // Повтор уже готовой задачи — она же, с файлами; цена, поднявшаяся выше показанной, повтору не мешает (он не платный).
  const done = await post({ plan, formats: ['ifc'], requestKey: key, maxCredits: -1 });
  assert.equal(done.job.id, first.job.id);
  assert.equal(done.job.status, 'ready');
  assert.deepEqual(charges, ['inst-k']);
  const meta = path.join(config.dataDir, 'cad-jobs', first.job.id, 'job.json');
  assert.equal(JSON.parse(fs.readFileSync(meta, 'utf8')).requestKey, key);

  // Тот же ключ у другого устройства — своя задача и своё списание.
  ctx.installId = 'inst-other';
  const other = await post({ plan, formats: ['ifc'], requestKey: key });
  assert.equal(other.status, 200);
  assert.notEqual(other.job.id, first.job.id);
  assert.deepEqual(charges, ['inst-k', 'inst-other']);
  await cad.idle();

  // Без ключа — как раньше: каждый запрос — новая задача и списание.
  ctx.installId = 'inst-k';
  const a = await post({ plan, formats: ['ifc'] });
  await cad.idle();
  const b = await post({ plan, formats: ['ifc'] });
  await cad.idle();
  assert.notEqual(a.job.id, b.job.id);
  assert.equal(charges.length, 4);

  // Ключ не по формату и план, на котором обработчик упадёт, — 400 до списания.
  for (const requestKey of ['short', 'x'.repeat(65), 'ключ-12345678', 'with space 1', 12345678]) {
    const r = await post({ plan, formats: ['ifc'], requestKey });
    assert.equal(r.status, 400, String(requestKey));
    assert.match(r.job.error, /ключ запроса/);
  }
  const broken = structuredClone(plan);
  broken.levels[0].openings[0].kind = 'arch';
  const refused = await post({ plan: broken, formats: ['ifc'], requestKey: 'broken-0001' });
  assert.equal(refused.status, 400);
  assert.match(refused.job.error, /тип проёма/);
  assert.equal(charges.length, 4);

  // Задача с этим ключом старше суток — уже новый запрос.
  const old = JSON.parse(fs.readFileSync(meta, 'utf8'));
  old.createdAt = new Date(Date.now() - 25 * 3600_000).toISOString();
  fs.writeFileSync(meta, JSON.stringify(old));
  const later = await post({ plan, formats: ['ifc'], requestKey: key });
  assert.equal(later.status, 200);
  assert.notEqual(later.job.id, first.job.id);
  assert.equal(charges.length, 5);
  await cad.idle();
});

test('cad: canopy — checked before charging, billed as cadTruss, gives IFC + STEP + cutting list', async () => {
  const cad = await setup(OK);
  const canopy = JSON.parse(fs.readFileSync(new URL('../../cad-worker/tests/structures/vault_canopy.json', import.meta.url), 'utf8'));
  const s = cad.inspect(canopy);
  assert.equal(s.type, 'canopy');
  assert.equal(s.frames, 4);
  assert.equal(cad.billingKind(s), 'cadTruss');
  assert.equal(cad.billingKind(cad.inspect(plan)), 'cadExport');
  assert.throws(() => cad.inspect({ ...canopy, shape: 'dome' }), /форма/);
  assert.throws(() => cad.inspect({ ...canopy, panels: 7 }), /чётным/);
  assert.throws(() => cad.inspect({ ...canopy, rise: 5 }), /Подъём/);
  assert.throws(() => cad.inspect({ ...canopy, profiles: { post: 'abc' } }), /Профиль/);
  const job = cad.create({ plan: canopy, formats: ['ifc'], title: 'Навес' }, 'inst-c', { credits: 20 });
  assert.deepEqual(job.formats, ['ifc', 'step', 'csv']);
  await cad.idle();
  const done = cad.status(job.id, 'inst-c');
  assert.equal(done.status, 'ready', done.message);
  assert.deepEqual(done.files, ['ifc', 'step', 'csv']);
  assert.equal(done.cutting.kg, 461.8);
  assert.equal(done.cutting.totals[0].layout, undefined);
  assert.equal(cad.filePath(job.id, 'inst-c', 'csv').name, 'Навес.csv');
});

test('cad: canopy — the shared rule for degenerate canopies (same as the worker)', async () => {
  const cad = await setup();
  const vault = sample('structures/vault_canopy.json');
  const gable = sample('structures/gable_canopy.json');
  assert.equal(cad.inspect(gable).shape, 'gable');
  // Скаты: подъём не меньше 10 см.
  for (const shape of ['gable', 'shed']) {
    for (const rise of [0, 0.05, 0.099]) {
      assert.throws(() => cad.inspect({ ...gable, shape, rise }), (e) => e.status === 400 && e.message === 'Подъём ската — не меньше 10 см.', `${shape} ${rise}`);
    }
    assert.equal(cad.inspect({ ...gable, shape, rise: 0.1 }).shape, shape);
  }
  // Плоский: подъём не нужен (обработчик ставит 0), но пределы поля те же.
  for (const rise of [0, 0.05, 1]) assert.equal(cad.inspect({ ...gable, shape: 'flat', rise }).shape, 'flat');
  assert.throws(() => cad.inspect({ ...gable, shape: 'flat', rise: 9 }), /rise/);
  // Любая форма: ферма ниже верха стоек хотя бы на 0,5 м (по умолчанию высота стоек 2,5 м, ферма 0,3 м).
  for (const shape of cad.CANOPY_SHAPES) {
    const spec = { ...vault, shape };
    assert.throws(() => cad.inspect({ ...spec, height: 2.5, trussDepth: 2.1 }),
      (e) => e.status === 400 && e.message === 'Высота фермы должна быть меньше высоты стоек хотя бы на 0,5 м.', shape);
    assert.throws(() => cad.inspect({ ...spec, height: 1.8, trussDepth: 1.31 }), /высота фермы/i, shape);
    assert.equal(cad.inspect({ ...spec, height: 2.5, trussDepth: 2 }).shape, shape);
    assert.equal(cad.inspect({ ...spec, height: undefined, trussDepth: undefined }).shape, shape);
  }
  assert.throws(() => cad.inspect({ ...vault, height: undefined, trussDepth: 2.01 }), /высота фермы/i);
  // Свод — прежнее правило подъёма.
  assert.throws(() => cad.inspect({ ...vault, rise: 0.04 }), /Подъём свода/);
});

test('cad: without the FreeCAD worker — features off, POST answers 503 before charging', async (t) => {
  const cad = await setup(); // обработчика нет
  delete process.env.CAD_JOBS_WITHOUT_WORKER;
  assert.equal(cad.accepting(), false);
  assert.deepEqual(cad.featureFlags(), { cadExport: false, cadDrawing: false, cadTruss: false });
  const http = await import('node:http');
  const charges = [];
  const send = (res, code, body) => { res.writeHead(code, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(body)); };
  const ctx = { installId: 'i', ip: '1', attested: true, consume: () => { charges.push(1); return { credits: 15 }; }, refund: () => {}, markRefunded: () => {}, send,
    readBody: async (req) => { let s = ''; for await (const c of req) s += c; return JSON.parse(s); } };
  const server = http.createServer(async (req, res) => {
    try { await cad.route(req, res, new URL(req.url, 'http://x'), ctx); } catch (e) { send(res, e.status || 500, { error: e.message, code: e.code }); }
  });
  await new Promise((r) => server.listen(0, r));
  t.after(() => server.close());
  const base = `http://127.0.0.1:${server.address().port}/v1/ai/cad`;
  for (const p of ['/quote', '/jobs']) {
    const r = await fetch(base + p, { method: 'POST', body: JSON.stringify({ plan }) });
    assert.equal(r.status, 503);
    assert.equal((await r.json()).code, 'feature_disabled');
  }
  assert.deepEqual(charges, []);
  process.env.CAD_JOBS_WITHOUT_WORKER = '1';
  assert.deepEqual(cad.featureFlags(), {});
  delete process.env.CAD_JOBS_WITHOUT_WORKER;
});

test('cad: deleting a queued job refunds it once; oversized or malformed canopies are refused before charging', async () => {
  const cad = await setup(); // обработчика нет, но очередь копится
  process.env.CAD_JOBS_WITHOUT_WORKER = '1';
  const refunds = [];
  cad.setHooks({ refund: (meta) => refunds.push(meta.credits) });
  const job = cad.create({ plan, formats: ['ifc'] }, 'inst-q', { credits: 15 });
  assert.equal(job.status, 'queued');
  cad.remove(job.id, 'inst-q');
  assert.deepEqual(refunds, [15]);
  delete process.env.CAD_JOBS_WITHOUT_WORKER;
  const canopy = JSON.parse(fs.readFileSync(new URL('../../cad-worker/tests/structures/vault_canopy.json', import.meta.url), 'utf8'));
  assert.throws(() => cad.inspect({ ...canopy, shape: 'gable', span: 30, length: 100, frameSpacing: 0.5, panels: 60, rise: 8 }), /слишком большой/);
  assert.throws(() => cad.inspect({ ...canopy, purlinEvery: 0 }), /purlinEvery/);
  assert.throws(() => cad.inspect({ ...canopy, purlinEvery: 100 }), /purlinEvery/);
  assert.throws(() => cad.inspect({ ...canopy, panels: '8' }), /числом/);
  assert.throws(() => cad.inspect({ ...canopy, profiles: { post: '1x1x1' } }), /Профиль/);
  assert.throws(() => cad.inspect({ ...canopy, profiles: { post: '80x80x50' } }), /Профиль/);
  assert.throws(() => cad.inspect({ ...canopy, profiles: ['80x80x3'] }), /Профили/);
  assert.equal(cad.inspect(canopy).type, 'canopy');
});
