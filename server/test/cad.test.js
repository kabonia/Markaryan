import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const plan = JSON.parse(fs.readFileSync(new URL('../../cad-worker/tests/plans/two_rooms.json', import.meta.url), 'utf8'));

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
