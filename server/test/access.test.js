// Чужое по номеру: каждый адрес с номером записи отвечает другой установке «не найдено», ничего не показывая и не меняя.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { startServer, install } from './with-server.js';

const ME = install(680), OTHER = install(681);
const id = (n) => `00000000-0000-4000-9000-${String(n).padStart(12, '0')}`;
const now = new Date().toISOString();

test('сметы, сканы, выгрузки, обращения, запросы цен, снимок модели и общий объект — только своей установке', async (t) => {
  const server = await startServer(t, { env: { BILLING_ENABLED: '1', ATTEST_MODE: 'off', HOUSE_SCANS_WITHOUT_WORKER: '1', CAD_JOBS_WITHOUT_WORKER: '1' }, files: {
    [`smeta-jobs/${id(1)}.json`]: { id: id(1), installId: ME, status: 'done', title: 'Моя смета', progress: 1, createdAt: now, updatedAt: now, result: { title: 'секрет сметы' } },
    [`smeta-jobs/${id(2)}.json`]: { id: id(2), installId: ME, status: 'quoted', title: 'Оценка', createdAt: now, updatedAt: now, quote: { credits: 5, max: 6, positions: 3, sheets: 1, usefulPages: 1 } },
    [`house-scans/${id(3)}/scan.json`]: { id: id(3), installId: ME, status: 'ready', bytes: 10, parts: 1, received: [0], createdAt: now, readyAt: now, result: { note: 'секрет скана' } },
    [`house-scans/${id(3)}/result/house.obj`]: 'v 0 0 0',
    [`house-scans/${id(4)}/scan.json`]: { id: id(4), installId: ME, status: 'uploading', bytes: 10, parts: 1, received: [], createdAt: now },
    [`cad-jobs/${id(5)}/job.json`]: { id: id(5), installId: ME, status: 'queued', title: 'секрет выгрузки', formats: ['ifc'], createdAt: now },
  } });
  const mine = (method, address, body, headers) => server.api(ME, method, address, body, headers);
  const ticket = (await mine('POST', '/v1/support/tickets', { text: 'секрет обращения' })).body.id;
  const tender = (await mine('POST', '/v1/tenders', { title: 'секрет цен', lines: [{ name: 'Плитка', unit: 'м²', quantity: 3 }] })).body.id;
  const { code } = (await mine('POST', '/v1/objects', { workspace: { id: 'w1', name: 'секрет объекта' } })).body;
  const model = (await mine('PUT', '/v1/share/model?title=x', Buffer.concat([Buffer.from('PK'), Buffer.alloc(200, 1)]))).body.id;
  const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8]), Buffer.alloc(200, 1)]);
  const probes = [
    ['GET', `/v1/ai/smeta/${id(1)}`], ['GET', `/v1/ai/smeta/${id(1)}/wait`], ['POST', `/v1/ai/smeta/${id(2)}/start`, {}], ['POST', `/v1/ai/smeta/${id(2)}/wait`, {}],
    ['GET', `/v1/ai/house/scans/${id(3)}`], ['GET', `/v1/ai/house/scans/${id(3)}/model.obj`], ['POST', `/v1/ai/house/scans/${id(4)}/wait`, {}], ['PUT', `/v1/ai/house/scans/${id(4)}/parts/0`, Buffer.alloc(10)],
    ['POST', `/v1/ai/house/scans/${id(4)}/complete`, {}], ['DELETE', `/v1/ai/house/scans/${id(3)}`],
    ['GET', `/v1/ai/cad/jobs/${id(5)}`], ['GET', `/v1/ai/cad/jobs/${id(5)}/model.ifc`], ['DELETE', `/v1/ai/cad/jobs/${id(5)}`],
    ['POST', `/v1/support/tickets/${ticket}/messages`, { text: 'чужое' }],
    ['GET', `/v1/tenders/${tender}`], ['POST', `/v1/tenders/${tender}/choose`, { bidId: 'x' }], ['POST', `/v1/tenders/${tender}/close`, {}], ['DELETE', `/v1/tenders/${tender}`], ['POST', `/v1/tenders/${tender}/review`, { checks: 5, ok: 5 }],
    ['PUT', `/v1/share/model/${model}/poster`, jpeg], ['PUT', `/v1/objects/${code}`, { baseVersion: 1, workspace: { id: 'w1', name: 'чужое' } }],
  ];
  for (const [method, address, body] of probes) {
    const answer = await server.api(OTHER, method, address, body);
    assert.ok([403, 404].includes(answer.status), `${method} ${address}: ${answer.status}`);
    assert.doesNotMatch(JSON.stringify(answer.body), /секрет/, address);
  }
  for (const address of ['/v1/ai/house/scans', '/v1/ai/cad/jobs', '/v1/support/tickets', '/v1/tenders', '/v1/billing/history', '/v1/news?since=0']) {
    assert.doesNotMatch(JSON.stringify((await server.api(OTHER, 'GET', address)).body), /секрет/, address);
  }
  // Хозяин видит всё, как было.
  assert.equal((await mine('GET', `/v1/ai/smeta/${id(1)}`)).body.result.title, 'секрет сметы');
  assert.equal((await mine('GET', `/v1/ai/house/scans/${id(3)}`)).body.result.note, 'секрет скана');
  assert.equal((await mine('GET', `/v1/ai/house/scans/${id(4)}`)).body.received.length, 0);
  assert.equal((await mine('GET', `/v1/ai/cad/jobs/${id(5)}`)).body.status, 'queued');
  assert.equal((await mine('GET', `/v1/tenders/${tender}`)).body.stoppedAt, null);
  assert.equal((await mine('GET', '/v1/support/tickets')).body.tickets[0].messages.length, 1);
  assert.equal((await mine('GET', `/v1/objects/${code}`)).body.workspace.name, 'секрет объекта');
  // Номер установки в ответах другим людям не встречается — ни хозяину, ни мастеру, ни участнику.
  const joined = await server.api(OTHER, 'GET', `/v1/objects/${code}`);
  assert.equal(joined.status, 200);
  assert.ok(!JSON.stringify(joined.body).includes(ME));
  const page = await (await fetch(`${server.base}/t/${tender}`)).text();
  assert.ok(!page.includes(ME));
  // Адреса с путём наружу не открываются.
  for (const address of ['/v1/ai/smeta/..%2f..%2fbilling', '/s/../../billing', '/m/..%2F..%2Fbilling.usdz', '/w/%2e%2e/0.jpg']) {
    const r = await fetch(server.base + address, { headers: { 'X-Install-ID': OTHER } });
    assert.ok(r.status >= 400, address);
    assert.ok(!(await r.text()).includes('accounts'), address);
  }
  assert.ok(fs.existsSync(path.join(server.dir, 'house-scans', id(3), 'result', 'house.obj')));
});
