// Перезапуск сервера посреди вызова ИИ: незавершённое списание возвращается само и один раз, повтор с тем же ключом не
// берёт второй раз. Потоковый чат: не дороже показанной цены, при обрыве — возврат, как у обычного ответа.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import { spawn } from 'node:child_process';
import { freePort } from './with-server.js';

const FAKE = await freePort(), PORT = await freePort();
const ID = '0aa1bb2cc3dd4ee5ff70', PACK = '0aa1bb2cc3dd4ee5ff71', OLD = '0aa1bb2cc3dd4ee5ff72';
const dir = './data-test-restart-refund';
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

test('перезапуск и поток: списания через сервер', async (t) => {
  let hang = true, calls = 0, cost = 0.0001, onCall = () => {};
  const fake = http.createServer(async (req, res) => {
    let raw = ''; for await (const chunk of req) raw += chunk;
    let body = {}; try { body = JSON.parse(raw); } catch { /* список моделей */ }
    if (req.method !== 'POST') { res.writeHead(200, { 'Content-Type': 'application/json' }); res.end('{"data":[]}'); return; }
    calls += 1; onCall();
    if (hang) return; // ответа нет — сервер «перезапускают» посреди вызова
    if (req.url.endsWith('/audio/speech')) { res.writeHead(200, { 'Content-Type': 'audio/mpeg' }); res.end(Buffer.alloc(600, 7)); return; }
    if (body.stream) {
      res.writeHead(200, { 'Content-Type': 'text/event-stream' });
      res.write(`data: ${JSON.stringify({ choices: [{ delta: { content: 'Начало' } }] })}\n\n`);
      if (raw.includes('ОБРЫВ')) { res.end('data: {"error":{"code":502,"message":"mid-stream"}}\n\n'); return; }
      res.end(`data: ${JSON.stringify({ choices: [{ delta: { content: ' и конец' } }], usage: { cost } })}\n\ndata: [DONE]\n\n`);
      return;
    }
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ choices: [{ message: { content: 'Ответ' } }], usage: { cost } }));
  }).listen(FAKE);
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(dir, { recursive: true });
  const acc = (extra) => ({ code: 'SP-TEST', credits: 100, createdAt: new Date().toISOString(), welcomePending: false, netRub: 100_000, costRub: 0, freeRub: 0, ...extra });
  // Данные прежней версии: списание без отметок новой версии — его не трогаем.
  const at = Date.now() - 60_000;
  fs.writeFileSync(`${dir}/billing.json`, JSON.stringify({ accounts: { [ID]: acc({ code: 'SP-1' }), [PACK]: acc({ code: 'SP-2', packs: { chat: 3 } }),
    [OLD]: acc({ code: 'SP-3', credits: 98, packUses: [{ kind: 'chat', used: {}, op: 'oldop', ref: 'old-key', charged: 2, at }] }) }, refs: {}, welcome: {} }));
  fs.writeFileSync(`${dir}/billing-ledger.log`, `${JSON.stringify({ at: new Date(at).toISOString(), installId: OLD, type: 'charge', kind: 'chat', credits: -2, balance: 98, op: 'oldop', ref: 'old-key' })}\n`);
  let child;
  const start = async () => {
    child = spawn(process.execPath, ['src/index.js'], {
      env: { ...process.env, PORT: String(PORT), DATA_DIR: dir, BILLING_ENABLED: '1', GIGACHAT_AUTH_KEY: '', YANDEX_API_KEY: '', OPENAI_API_KEY: '', BFL_API_KEY: '', HERMES_BASE: '',
        OPENROUTER_API_KEY: 'sk-or-test', OPENROUTER_BASE: `http://127.0.0.1:${FAKE}/or`, OPENROUTER_MODELS: 'openai/gpt-6.2-astra' }, stdio: ['ignore', 'pipe', 'ignore'] });
    await new Promise((resolve) => child.stdout.on('data', (d) => { if (String(d).includes('server on')) resolve(); }));
  };
  const kill = () => new Promise((resolve) => { child.once('exit', resolve); child.kill('SIGKILL'); });
  t.after(() => { child.kill('SIGKILL'); fake.closeAllConnections(); fake.close(); fs.rmSync(dir, { recursive: true, force: true }); });
  const post = (install, body, headers = {}) => fetch(`http://127.0.0.1:${PORT}/v1/ai/chat`, { method: 'POST', headers: { 'X-Install-ID': install, 'Content-Type': 'application/json', ...headers },
    body: JSON.stringify({ messages: [{ role: 'user', text: 'Вопрос' }], ...body }) });
  const get = async (install, path) => (await fetch(`http://127.0.0.1:${PORT}/v1/billing/${path}`, { headers: { 'X-Install-ID': install } })).json();
  const interrupted = async (install, body, pause) => {
    const reached = new Promise((resolve) => { onCall = resolve; });
    const request = post(install, body).then((r) => r.text()).catch(() => 'обрыв');
    await reached; await wait(pause); await kill(); await request;
  };
  await start();

  await t.test('кредиты: вернулись после перезапуска — и когда файл баланса уже записан, и когда ещё нет', async () => {
    for (const [key, pause] of [['late', 500], ['early', 0]]) {
      await interrupted(ID, { requestKey: key }, pause);
      await start();
      assert.equal((await get(ID, 'me')).credits, 100, key);
    }
    await kill(); await start();
    assert.equal((await get(ID, 'me')).credits, 100, 'второй перезапуск ничего не добавляет');
    const row = (await get(ID, 'history')).operations.find((o) => o.ref === 'late');
    assert.equal(row.status, 'failed');
    assert.equal(row.net, 0);
  });

  await t.test('пакет: единица вернулась ровно одна', async () => {
    for (const pause of [500, 0]) {
      await interrupted(PACK, { requestKey: `pack${pause}` }, pause);
      await start(); await kill(); await start();
      const me = await get(PACK, 'me');
      assert.deepEqual([me.credits, me.packs.chat], [100, 3], `пауза ${pause}`);
    }
  });

  await t.test('повтор с тем же ключом: прерванный — одно списание; готовый до перезапуска — без второго', async () => {
    hang = false;
    assert.equal((await post(ID, { requestKey: 'late' })).status, 200);
    const once = (await get(ID, 'me')).credits;
    assert.ok(once < 100);
    await wait(400); await kill(); await start();
    assert.equal((await get(ID, 'me')).credits, once, 'готовое не возвращается');
    assert.equal((await post(ID, { requestKey: 'late' })).status, 200);
    assert.equal((await get(ID, 'me')).credits, once, 'повтор после перезапуска — бесплатно');
    assert.equal((await post(ID, { requestKey: 'new' })).status, 200);
    assert.ok((await get(ID, 'me')).credits < once, 'новый ключ — платно');
  });

  await t.test('озвучка: ни вопросов дня, ни кредитов не тратит — и после перезапуска тоже', async () => {
    const say = (text) => fetch(`http://127.0.0.1:${PORT}/v1/ai/tts`, { method: 'POST', headers: { 'X-Install-ID': ID, 'Content-Type': 'application/json' }, body: JSON.stringify({ text }) });
    const state = async () => { const m = await get(ID, 'me'); return [m.credits, m.freeUsed]; };
    const before = await state();
    assert.equal((await say('Готово')).status, 200);
    assert.deepEqual(await state(), before);
    await wait(400); await kill(); await start();
    assert.deepEqual(await state(), before);
  });

  await t.test('данные прежней версии: списание без отметки не возвращается', async () => {
    assert.equal((await get(OLD, 'me')).credits, 98);
  });

  await t.test('поток: не дороже показанной цены; обрыв после начала — возврат', async () => {
    const v2 = { 'X-App-Pricing': '2' };
    for (const headers of [{}, v2]) {
      const before = (await get(PACK, 'me')).packs.chat; // единицы пакета сначала закончим
      for (let i = 0; i < (before || 0); i += 1) await (await post(PACK, {}, headers)).text();
      cost = 0.0001;
      const b0 = (await get(PACK, 'me')).credits;
      hang = false;
      const plain = await post(PACK, {}, headers); await plain.text();
      cost = 5;
      const b1 = (await get(PACK, 'me')).credits;
      await (await post(PACK, {}, headers)).text();
      const shown = b1 - (await get(PACK, 'me')).credits; // обычный дорогой ответ: ровно показанная цена
      assert.ok(b0 >= b1 && shown > 0);
      const b2 = (await get(PACK, 'me')).credits;
      const text = await (await post(PACK, { stream: true }, headers)).text();
      assert.match(text, /"done":true/);
      assert.equal(b2 - (await get(PACK, 'me')).credits, shown, 'поток — столько же, сколько обычный ответ');
      const b3 = (await get(PACK, 'me')).credits;
      const broken = await (await post(PACK, { stream: true, messages: [{ role: 'user', text: 'ОБРЫВ' }] }, headers)).text();
      assert.match(broken, /Начало/);
      assert.match(broken, /"error"/);
      assert.equal((await get(PACK, 'me')).credits, b3, 'обрыв — кредиты вернулись');
    }
  });

  await t.test('поток с ключом: повтор отдаёт тот же ответ без второго списания; не хватает кредитов — 402', async () => {
    cost = 0.0001;
    const first = await (await post(ID, { stream: true, requestKey: 'stream' })).text();
    const balance = (await get(ID, 'me')).credits, seen = calls;
    const again = await (await post(ID, { stream: true, requestKey: 'stream' })).text();
    assert.match(first, /Начало/);
    assert.match(again, /Начало и конец/);
    assert.match(again, /"done":true/);
    assert.equal(calls, seen);
    assert.equal((await get(ID, 'me')).credits, balance);
    const empty = await post('0aa1bb2cc3dd4ee5ff79', { stream: true });
    assert.equal(empty.status, 402);
    assert.ok((await empty.json()).error);
  });
});

test('сбой в любой момент между журналом и файлом баланса: возврат ровно один', async () => {
  const { config } = await import('../src/config.js');
  const dataDir = fs.mkdtempSync('./data-test-restart-unit-'), before = config.dataDir;
  config.dataDir = dataDir;
  process.env.BILLING_ENABLED = '1';
  const billing = await import('../src/billing.js');
  const file = `${dataDir}/billing.json`, ledger = `${dataDir}/billing-ledger.log`;
  const A = '0aa1bb2cc3dd4ee5ff80';
  try {
    for (const [name, packs, kind, start] of [['кредиты', {}, 'json', { credits: 50 }], ['пакет', { json: 2 }, 'json', { credits: 50 }], ['квота дня', {}, 'helper', { credits: 50 }]]) {
      // Снимки диска: после каждой записи. Сервер мог погибнуть на любом сочетании «файл старше журнала».
      const fresh = () => { fs.rmSync(ledger, { force: true }); fs.writeFileSync(file, JSON.stringify({ accounts: { [A]: { code: 'SP-A', createdAt: new Date().toISOString(), welcomePending: false, netRub: 9_999, costRub: 0, freeRub: 0, packs: { ...packs }, ...start } }, refs: {}, welcome: {} })); billing.reload(); };
      const read = (f) => { try { return fs.readFileSync(f, 'utf8'); } catch { return ''; } };
      const boot = (json, log, olderFile) => {
        fs.writeFileSync(file, json); fs.writeFileSync(ledger, log);
        const t = olderFile ? new Date(Date.now() - 60_000) : new Date(Date.now() + 1_000);
        fs.utimesSync(file, t, t); billing.reload();
      };
      const view = () => { const m = billing.me(A); return { credits: m.credits, packs: m.packs, free: m.freeUsed.helper || 0 }; };
      fresh(); billing.me(A); billing.flush();
      const clean = view(), json0 = read(file);
      const paid = billing.chargeCall(A, kind, {}, '', { attested: true, ref: 'k', live: true });
      billing.flush();
      const json1 = read(file), log1 = read(ledger);
      billing.refund(A, kind, paid.credits, { op: paid.op }); billing.flush();
      const log2 = read(ledger);
      // Квота дня до записи в файл не занята — возвращать нечего; остальное обязано вернуться к исходному.
      for (const [what, json, log, older] of [['файл до списания', json0, log1, true], ['файл после списания, журнал новее', json1, log1, true], ['файл после списания', json1, log1, false],
        ['возврат уже в журнале, файл не успел', json1, log2, true], ['возврат в журнале, файл до списания', json0, log2, true]]) {
        boot(json, log, older);
        billing.recoverInterrupted();
        assert.deepEqual(view(), clean, `${name}: ${what}`);
        for (let i = 0; i < 2; i += 1) { billing.reload(); assert.equal(billing.recoverInterrupted(), 0, `${name}: ${what}, ещё запуск`); assert.deepEqual(view(), clean, `${name}: ${what}, ещё запуск`); }
      }
      // Готовое не возвращается, даже если файл отстал.
      fresh();
      const done = billing.chargeCall(A, kind, {}, '', { attested: true, ref: 'k2', live: true });
      billing.flush();
      const json3 = read(file);
      billing.settle(A, kind, {}, 0, 0, done); billing.flush();
      const after = view();
      if (kind !== 'helper') {
        boot(json3, read(ledger), true);
        assert.equal(billing.recoverInterrupted(), 0, `${name}: готово`);
        assert.deepEqual(view(), after, `${name}: готово`);
      }
      // Право на повтор — одно, только для операций до запуска и с тем же ключом.
      assert.equal(billing.claimRepeat(A, kind, 'k2', 0), null);
      assert.equal(billing.claimRepeat(A, kind, 'другой', Date.now() + 1), null);
      const claim = billing.claimRepeat(A, kind, 'k2', Date.now() + 1);
      assert.ok(claim.budgetUsd > 0);
      assert.equal(billing.claimRepeat(A, kind, 'k2', Date.now() + 1), null);
      claim.undo();
      assert.ok(billing.claimRepeat(A, kind, 'k2', Date.now() + 1), 'ИИ не справился — право осталось');
      // Задание со своим файлом (без live) не трогаем.
      billing.chargeCall(A, 'smeta', {}, '', { attested: true, ref: 'job' }); billing.flush();
      const jobs = view(); billing.reload();
      assert.equal(billing.recoverInterrupted(), 0);
      assert.deepEqual(view(), jobs);
    }
  } finally { billing.reset(); config.dataDir = before; fs.rmSync(dataDir, { recursive: true, force: true }); }
});
