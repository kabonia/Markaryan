// Вопрос Нике: 20 в день бесплатно, дальше 1 кредит за ответ, озвученный ответ — внутри вопроса. Без согласия человека
// кредиты не списываются; прежние сборки (без maxCredits) работают как раньше.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import { spawn } from 'node:child_process';
import { freePort } from './with-server.js';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'nika-question-'));
process.env.BILLING_ENABLED = '1';
const billing = await import('../src/billing.js');
const voice = await import('../src/answer-voice.js');
const ID = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const FREE = billing.HELPER_FREE_PER_DAY;

test('бесплатные кончились: без согласия — отказ с ценой и без списания, с согласием — 1 кредит', () => {
  billing.reset();
  const id = ID(1);
  billing.account(id, '', { attested: true });
  for (let i = 0; i < FREE; i += 1) assert.equal(billing.chargeCall(id, 'assistant', {}, '', { maxCredits: 0 }).credits, 0, `бесплатный ${i}`);
  assert.deepEqual(billing.question(id), { free: FREE, used: FREE, left: 0, price: 1, voice: true, balance: 10 });
  assert.throws(() => billing.chargeCall(id, 'assistant', {}, '', { maxCredits: 0 }),
    (e) => e.status === 402 && e.code === 'ask_pay' && e.price === 1 && e.balance === 10 && /закончились/.test(e.message));
  assert.equal(billing.account(id).credits, 10, 'ничего не списано');
  assert.equal(billing.chargeCall(id, 'assistant', {}, '', { maxCredits: 1 }).credits, 1);
  assert.equal(billing.account(id).credits, 9);
  // Прежние сборки поля не присылают — для них как раньше.
  assert.equal(billing.chargeCall(id, 'helper').credits, 1);
  // Согласие на 1 кредит не разрешает списать больше: вопрос с фото стоит дороже.
  assert.throws(() => billing.chargeCall(id, 'vision', {}, '', { maxCredits: 1 }), (e) => e.code === 'ask_pay' && e.price === 3);
  // Мусор вместо числа — это «не согласился».
  assert.throws(() => billing.chargeCall(id, 'helper', {}, '', { maxCredits: 'да' }), (e) => e.code === 'ask_pay');
});

test('кредитов нет — «не хватает» с ценой и остатком, а не вопрос о согласии', () => {
  billing.reset();
  const id = ID(2);
  billing.account(id, '', { attested: true });
  for (let i = 0; i < FREE; i += 1) billing.chargeCall(id, 'helper');
  for (let i = 0; i < 10; i += 1) billing.chargeCall(id, 'helper');
  assert.throws(() => billing.chargeCall(id, 'helper', {}, '', { maxCredits: 0 }), (e) => e.status === 402 && e.code === 'no_credits' && e.price === 1 && e.balance === 0);
  assert.throws(() => billing.chargeCall(id, 'json'), (e) => e.code === 'no_credits' && e.price === 7 && e.balance === 0);
});

test('цена вопроса — всегда 1 кредит, какой бы длинной ни была переписка; единицы пакета — раньше кредитов и без вопроса', () => {
  billing.reset();
  const id = ID(3);
  billing.account(id, '', { attested: true });
  assert.equal(billing.price('assistant', { v2: true, credits: 4 }), 1);
  assert.equal(billing.price('helper', { v2: true, credits: 4 }), 1);
  for (let i = 0; i < FREE; i += 1) billing.chargeCall(id, 'helper');
  billing.account(id).packs = { helper: 2 };
  const pack = billing.chargeCall(id, 'assistant', { v2: true, credits: 4 }, '', { maxCredits: 0 });
  assert.deepEqual([pack.pack, pack.credits], [true, 0]);
  assert.equal(billing.account(id).packs.helper, 1);
  billing.refund(id, 'assistant', 0, { op: pack.op });
  assert.equal(billing.account(id).packs.helper, 2, 'сбой — единица вернулась');
});

test('фраза была не к Нике — вопрос не считается: возвращается кредит или бесплатная попытка, один раз', () => {
  billing.reset();
  const id = ID(4);
  billing.account(id, '', { attested: true });
  const free = billing.chargeCall(id, 'assistant', {}, '', { live: true });
  billing.settle(id, 'assistant', {}, 0, 0, free);
  assert.equal(billing.question(id).used, 1);
  assert.equal(billing.unanswered(id, free.op), true);
  assert.equal(billing.question(id).used, 0);
  for (let i = 0; i < FREE; i += 1) billing.chargeCall(id, 'assistant');
  const paid = billing.chargeCall(id, 'assistant', {}, '', { maxCredits: 1 });
  billing.settle(id, 'assistant', {}, 0, 0, paid);
  assert.equal(billing.account(id).credits, 9);
  assert.equal(billing.unanswered(id, paid.op), true);
  assert.equal(billing.account(id).credits, 10);
  assert.equal(billing.unanswered(id, paid.op), false);
  assert.equal(billing.unanswered(ID(5), paid.op), false, 'чужая операция');
  assert.equal(billing.account(id).credits, 10);
  // Рендер так не возвращают.
  const render = billing.chargeCall(id, 'imageEdit');
  assert.equal(billing.unanswered(id, render.op), false);
});

test('за фразу не к Нике не платят: возвращается и дробь кредита, расход — за счёт сервера', () => {
  billing.reset();
  const id = ID(10);
  const acc = billing.account(id, '', { attested: true });
  for (let i = 0; i < FREE; i += 1) billing.chargeCall(id, 'assistant');
  const units = { v2: true, credits: 1 };
  const kept = billing.chargeCall(id, 'assistant', units, '', { maxCredits: 1, live: true });
  billing.settle(id, 'assistant', units, 0.0004, 0, kept);
  const carry = acc.carry;
  assert.ok(carry > 0.9, 'за настоящий вопрос переплаченная дробь идёт в следующую работу');
  const aside = billing.chargeCall(id, 'assistant', units, '', { maxCredits: 1, live: true });
  billing.settle(id, 'assistant', units, 0.0004, 0, aside);
  billing.spent(id, 0.0004);
  const cost = [acc.costRub, acc.freeCostRub || 0];
  assert.equal(billing.unanswered(id, aside.op, 0.0004), true);
  assert.equal(acc.credits, 9);
  assert.equal(acc.carry, carry, 'и дробь — как до этой фразы');
  assert.deepEqual([acc.costRub, acc.freeCostRub], [Math.round((cost[0] - 0.04) * 100) / 100, Math.round((cost[1] + 0.04) * 100) / 100]);
});

test('звонок забыли рядом с телевизором: дальше сервер молчит сам, пока к Нике не обратятся', () => {
  billing.reset();
  const id = ID(11);
  billing.account(id, '', { attested: true });
  const aside = () => { const paid = billing.chargeCall(id, 'assistant', {}, '', { maxCredits: 1 }); billing.settle(id, 'assistant', {}, 0, 0, paid); billing.unanswered(id, paid.op); };
  for (let i = 0; i < 149; i += 1) aside();
  assert.equal(billing.tooNoisy(id), false);
  aside();
  assert.equal(billing.tooNoisy(id), true);
  assert.deepEqual([billing.question(id).used, billing.account(id).credits], [0, 10], 'ни вопросов, ни кредитов не ушло');
  billing.addressed(id);
  assert.equal(billing.tooNoisy(id), false, 'к ней обратились — слушает снова');
  billing.account(id).overheard.day = '2020-01-01';
  billing.account(id).overheard.row = 999;
  assert.equal(billing.tooNoisy(id), false, 'вчерашний счёт не действует');
  assert.equal(billing.tooNoisy(ID(12)), false);
});

test('бесплатную попытку, взятую до полуночи, новому дню не возвращаем', () => {
  billing.reset();
  const id = ID(13);
  billing.account(id, '', { attested: true });
  const late = billing.chargeCall(id, 'assistant');
  billing.account(id).packUses[0].at -= 86_400_000;
  billing.chargeCall(id, 'assistant');
  billing.account(id).freeUsed.helper = 1; // сегодня — один вопрос
  billing.refund(id, 'assistant', 0, { op: late.op });
  assert.equal(billing.question(id).used, 1);
});

test('пустой дизайн: второй заход — за счёт сервера, один на оплаченный и не больше трёх в день', () => {
  billing.reset();
  const id = ID(14);
  billing.compensate(id, 100, 'x');
  const pay = (ref) => { const paid = billing.chargeCall(id, 'json', {}, '', { ref, live: true }); return () => billing.settle(id, 'json', {}, 0, 0, paid); };
  const done = pay('d1');
  assert.equal(billing.claimRedo(id, 'json', 'd1'), null, 'первый ещё идёт');
  done();
  const claim = billing.claimRedo(id, 'json', 'd1');
  assert.ok(claim.budgetUsd > 0);
  assert.equal(billing.claimRedo(id, 'json', 'd1'), null, 'второго права нет');
  claim.undo();
  assert.ok(billing.claimRedo(id, 'json', 'd1'), 'ИИ не справился — право осталось');
  assert.equal(billing.claimRedo(id, 'vision', 'd1'), null, 'другая работа');
  assert.equal(billing.claimRedo(ID(15), 'json', 'd1'), null, 'чужая работа');
  for (const ref of ['d2', 'd3', 'd4']) pay(ref)();
  assert.deepEqual(['d2', 'd3', 'd4'].map((ref) => Boolean(billing.claimRedo(id, 'json', ref))), [true, true, false]);
});

test('подарок: кредиты уже тратили или покупали — об этом сказано', () => {
  billing.reset();
  const id = ID(16);
  assert.equal(billing.me(id, { attested: true }).welcomeUsed, false);
  billing.spent(id, 0.01, { free: true });
  assert.equal(billing.me(id, { attested: true }).welcomeUsed, false, 'бесплатные вопросы подарка не трогают');
  billing.spent(id, 0.01);
  assert.equal(billing.me(id, { attested: true }).welcomeUsed, true);
});

test('второй круг ответа — часть вопроса: право одно, только у отвеченного вопроса', () => {
  billing.reset();
  const id = ID(6);
  billing.account(id, '', { attested: true });
  const first = billing.chargeCall(id, 'assistant', {}, '', { ref: 'k1', live: true });
  assert.equal(billing.claimFollowUp(id, 'k1'), null, 'ответа ещё нет');
  billing.settle(id, 'assistant', {}, 0, 0, first);
  assert.equal(billing.claimFollowUp(id, 'другой'), null);
  assert.equal(billing.claimFollowUp(ID(7), 'k1'), null, 'чужой вопрос');
  const claim = billing.claimFollowUp(id, 'k1');
  assert.ok(claim);
  assert.equal(billing.claimFollowUp(id, 'k1'), null);
  claim.undo();
  assert.ok(billing.claimFollowUp(id, 'k1'), 'ИИ не справился — право осталось');
  billing.flush(); billing.reload();
  assert.equal(billing.claimFollowUp(id, 'k1'), null, 'и после перезапуска второй раз не даётся');
});

test('запас голоса: у каждого ответа свой, вышло время — нет, недосказанное не копится', () => {
  voice.reset();
  const id = ID(8), now = Date.now();
  assert.equal(voice.take(id, 100, { now }), null, 'без вопроса запаса нет');
  voice.open(id, { now });
  const first = voice.take(id, 700, { now });
  assert.deepEqual(first, { paid: false, chars: 700 });
  voice.giveBack(id, first, { now });
  assert.ok(voice.take(id, voice.ANSWER_CHARS, { now }), 'несказанное вернулось');
  assert.equal(voice.take(id, 1, { now }), null);
  for (let i = 0; i < 5; i += 1) voice.open(id, { now });
  assert.ok(voice.take(id, voice.ANSWER_CHARS, { now }) && voice.take(id, voice.ANSWER_CHARS, { now }));
  assert.equal(voice.take(id, voice.ANSWER_CHARS, { now }), null, 'не больше двух ответов');
  voice.open(id, { paid: true, now });
  assert.equal(voice.take(id, 100, { now }).paid, true, 'за вопрос платили — его голос из него');
  assert.equal(voice.take(id, 100, { now: now + 11 * 60_000 }), null);
});

test('через сервер: вопрос и его голос — одно; согласие, второй круг, повторы и прежние сборки', async (t) => {
  const FAKE = await freePort(), PORT = await freePort(), QUIET = 'посторонний разговор';
  const MP3 = Buffer.concat([Buffer.from([0xff, 0xfb, 0x90, 0x64]), Buffer.alloc(900, 5)]);
  let asked = 0, spoken = 0, broken = false;
  const fake = http.createServer(async (req, res) => {
    let raw = ''; for await (const chunk of req) raw += chunk;
    if (req.method !== 'POST') { res.end('{"data":[]}'); return; }
    if (broken) { res.writeHead(400, { 'Content-Type': 'application/json' }); res.end('{"error":{"message":"bad"}}'); return; }
    if (req.url === '/or/audio/speech') { spoken += 1; res.writeHead(200, { 'Content-Type': 'audio/mpeg' }); res.end(MP3); return; }
    asked += 1;
    const body = JSON.parse(raw);
    const say = { say: `Ответ номер ${asked}`, actions: [], remember: [], forget: [], expectReply: false, emotion: 'neutral', addressed: !raw.includes(QUIET) };
    const content = body.response_format ? JSON.stringify(say) : `Ответ номер ${asked}`;
    if (body.stream) {
      res.writeHead(200, { 'Content-Type': 'text/event-stream' });
      res.end(`data: ${JSON.stringify({ choices: [{ delta: { content } }], usage: { cost: 0.0004 } })}\n\ndata: [DONE]\n\n`);
      return;
    }
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ choices: [{ finish_reason: 'stop', message: { content } }], usage: { cost: 0.0004 } }));
  }).listen(FAKE);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'nika-question-http-'));
  const NEW = '0bb1bb2cc3dd4ee5ff01', OLD = '0bb1bb2cc3dd4ee5ff02', POOR = '0bb1bb2cc3dd4ee5ff03';
  const acc = (code, credits) => ({ code, credits, createdAt: new Date().toISOString(), welcomePending: false, netRub: 100_000, costRub: 0, freeRub: 0 });
  fs.writeFileSync(`${dir}/billing.json`, JSON.stringify({ accounts: { [NEW]: acc('SP-1', 50), [OLD]: acc('SP-2', 50), [POOR]: acc('SP-3', 0) }, refs: {}, welcome: {} }));
  // Цены моделей — как у настоящего помощника (скачанный список лежит в папке данных): вопрос помещается в свой бюджет.
  fs.writeFileSync(`${dir}/model-prices.json`, JSON.stringify({ prices: { 'anthropic/claude-haiku-5.5': { prompt: 1e-7, completion: 5e-7, request: 0 } } }));
  let child;
  const start = async () => {
    child = spawn(process.execPath, ['src/index.js'], {
      env: { ...process.env, PORT: String(PORT), DATA_DIR: dir, BILLING_ENABLED: '1', BILLING_HELPER_FREE: '2', LIMIT_TTS: '1', AI_PROVIDERS: 'openrouter', GIGACHAT_AUTH_KEY: '', YANDEX_API_KEY: '', HERMES_API_KEY: '',
        HERMES_BASE: '', OPENROUTER_API_KEY: 'sk-or-test', OPENROUTER_BASE: `http://127.0.0.1:${FAKE}/or`, APP_TOKEN: '', ATTEST_MODE: 'off', ATTEST_STRICT: '' }, stdio: ['ignore', 'pipe', 'ignore'] });
    await new Promise((resolve) => child.stdout.on('data', (d) => { if (String(d).includes('server on')) resolve(); }));
  };
  const stop = () => new Promise((resolve) => { child.once('exit', resolve); child.kill('SIGTERM'); });
  t.after(() => { child.kill('SIGKILL'); fake.closeAllConnections(); fake.close(); fs.rmSync(dir, { recursive: true, force: true }); });
  await start();
  const post = async (id, p, body, headers = {}) => {
    const r = await fetch(`http://127.0.0.1:${PORT}${p}`, { method: 'POST', headers: { 'X-Install-ID': id, 'Content-Type': 'application/json', 'X-App-Pricing': '2', ...headers }, body: JSON.stringify(body) });
    const type = r.headers.get('content-type') || '';
    return { status: r.status, body: type.includes('json') ? await r.json() : type.includes('event-stream') ? await r.text() : Buffer.from(await r.arrayBuffer()) };
  };
  const ask = (id, extra = {}) => post(id, '/v1/ai/assistant', { text: 'сколько плитки', history: [], memory: [], tools: [], screen: { id: 'home', title: 'Дом' }, language: 'ru', capabilities: ['ignore', 'results'], ...extra });
  const say = (id, text) => post(id, '/v1/ai/tts', { text, voice: 'female', language: 'ru', lock: true });
  const me = async (id) => (await fetch(`http://127.0.0.1:${PORT}/v1/billing/me`, { headers: { 'X-Install-ID': id } })).json();

  await t.test('ответ и три его фразы — один вопрос; остаток приходит вместе с ответом', async () => {
    const r = await ask(NEW, { requestKey: 'q1', maxCredits: 0 });
    assert.equal(r.status, 200);
    assert.deepEqual(r.body.question, { free: 2, used: 1, left: 1, price: 1, voice: true, balance: 50 });
    for (const text of ['Первая фраза ответа', 'Вторая фраза ответа', 'Третья фраза ответа']) assert.equal((await say(NEW, text)).status, 200, text);
    const after = await me(NEW);
    assert.deepEqual([after.freeUsed.helper, after.credits, after.question.left], [1, 50, 1]);
    assert.equal(after.welcomeCredits, 10);
  });

  await t.test('фразы без вопроса — в дневном лимите озвучки, без вопросов и кредитов', async () => {
    assert.equal((await say(OLD, 'Секунду, первая своя фраза')).status, 200);
    assert.equal((await say(OLD, 'Вторая своя фраза')).status, 429);
    const after = await me(OLD);
    assert.deepEqual([after.freeUsed, after.credits], [{}, 50]);
  });

  await t.test('фраза не к Нике вопроса не тратит', async () => {
    const r = await ask(NEW, { text: QUIET, requestKey: 'aside', maxCredits: 0 });
    assert.equal(r.body.addressed, false);
    assert.equal(r.body.question.left, 1);
  });

  await t.test('бесплатные кончились: сначала вопрос, после «да» — 1 кредит вместе с голосом', async () => {
    assert.equal((await ask(NEW, { requestKey: 'q2', maxCredits: 0 })).body.question.left, 0);
    const before = asked;
    const refused = await ask(NEW, { requestKey: 'q3', maxCredits: 0 });
    assert.equal(refused.status, 402);
    assert.deepEqual([refused.body.code, refused.body.price, refused.body.balance], ['ask_pay', 1, 50]);
    assert.equal(asked, before, 'ИИ не спрашивали');
    assert.equal((await me(NEW)).credits, 50);
    const agreed = await ask(NEW, { requestKey: 'q3', maxCredits: 1 });
    assert.equal(agreed.status, 200);
    assert.equal(agreed.body.question.balance, 49);
    for (const text of ['Платный ответ, фраза один', 'Платный ответ, фраза два']) assert.equal((await say(NEW, text)).status, 200);
    assert.equal((await me(NEW)).credits, 49, 'голос отдельно не списан');
    // Повтор того же ключа (оборвалась связь) — тот же ответ без списания.
    assert.equal((await ask(NEW, { requestKey: 'q3', maxCredits: 1 })).body.say, agreed.body.say);
    assert.equal((await me(NEW)).credits, 49);
  });

  await t.test('второй круг и его повтор — бесплатно, и после перезапуска сервера', async () => {
    const second = await ask(NEW, { requestKey: 'q3-2', parentKey: 'q3', maxCredits: 0, results: [{ name: 'x', ok: true, text: 'да' }] });
    assert.equal(second.status, 200);
    assert.equal((await ask(NEW, { requestKey: 'q3-2', parentKey: 'q3', maxCredits: 0 })).body.say, second.body.say, 'повтор — тот же ответ');
    assert.equal((await me(NEW)).credits, 49);
    assert.equal((await ask(NEW, { requestKey: 'q3-3', parentKey: 'q3', maxCredits: 0 })).status, 402, 'третий круг — уже вопрос');
    await ask(NEW, { requestKey: 'q4', maxCredits: 1 });
    assert.equal((await me(NEW)).credits, 48);
    await new Promise((resolve) => setTimeout(resolve, 400)); // баланс пишется на диск с задержкой
    await stop(); await start();
    assert.equal((await ask(NEW, { requestKey: 'q4-2', parentKey: 'q4', maxCredits: 0 })).status, 200);
    assert.equal((await me(NEW)).credits, 48);
  });

  await t.test('помощник поддержки — та же квота и то же согласие, поток тоже', async () => {
    const chat = (extra) => post(NEW, '/v1/ai/chat', { tier: 'helper', messages: [{ role: 'user', text: 'как снять комнату' }], ...extra });
    const refused = await chat({ maxCredits: 0 });
    assert.deepEqual([refused.status, refused.body.code], [402, 'ask_pay']);
    const stream = await chat({ maxCredits: 0, stream: true });
    assert.deepEqual([stream.status, stream.body.code], [402, 'ask_pay'], 'отказ до открытия потока');
    const answer = await chat({ maxCredits: 1, stream: true });
    assert.match(answer.body, /"done":true,"question":\{"free":2/);
    assert.equal((await me(NEW)).credits, 47);
    assert.equal((await say(NEW, 'Ответ помощника вслух')).status, 200);
    assert.equal((await me(NEW)).credits, 47);
  });

  await t.test('сбой ИИ: вопрос возвращается, право на согласие остаётся', async () => {
    broken = true;
    const r = await ask(NEW, { requestKey: 'q5', maxCredits: 1 });
    assert.ok(r.status >= 400);
    assert.equal((await me(NEW)).credits, 47);
    broken = false;
    assert.equal((await ask(NEW, { requestKey: 'q5', maxCredits: 1 })).status, 200);
    assert.equal((await me(NEW)).credits, 46);
  });

  await t.test('прежняя сборка: бесплатные, потом кредит за вопрос; голос больше не списывается', async () => {
    for (let i = 0; i < 2; i += 1) assert.equal((await ask(OLD)).status, 200);
    assert.equal((await me(OLD)).credits, 50);
    assert.equal((await ask(OLD)).status, 200);
    assert.equal((await me(OLD)).credits, 49);
    const before = spoken;
    for (const text of ['Старая сборка, фраза один', 'Старая сборка, фраза два']) assert.equal((await say(OLD, text)).status, 200);
    assert.equal(spoken, before + 2);
    assert.equal((await me(OLD)).credits, 49);
  });

  await t.test('другие функции: дороже цены с кнопки не списываем — отказ с настоящей ценой', async () => {
    const before = [asked, (await me(OLD)).credits];
    const image = 'A'.repeat(2_000);
    const json = (maxCredits) => post(OLD, '/v1/ai/json', { name: 'design_proposal', schema: { type: 'object' }, messages: [{ role: 'user', text: 'кухня' }], requestKey: 'd1', ...(maxCredits === undefined ? {} : { maxCredits }) });
    for (const [what, r] of [['дизайн', await json(1)], ['материал', await post(OLD, '/v1/ai/material-identify', { image, maxCredits: 0 })],
      ['цены', await post(OLD, '/v1/ai/price-estimate', { city: 'Казань', items: [{ name: 'Плитка керамическая 60×60', unit: 'м²' }], maxCredits: 0 })],
      ['вопрос с фото', await post(OLD, '/v1/ai/chat', { tier: 'helper', messages: [{ role: 'user', text: 'что это', image }], maxCredits: 0 })]]) {
      assert.deepEqual([r.status, r.body.code, r.body.balance], [402, 'ask_pay', before[1]], what);
      assert.ok(r.body.price > 0, what);
    }
    assert.deepEqual([asked, (await me(OLD)).credits], before, 'ни вызова, ни списания');
    // Прежняя сборка (без поля) или согласие на эту цену — как раньше.
    assert.notEqual((await json(undefined)).body.code, 'ask_pay');
    assert.notEqual((await json(500)).body.code, 'ask_pay');
  });

  await t.test('рядом говорит телевизор: полтораста чужих фраз подряд — дальше молчим без ИИ; обратились к Нике — отвечаем', async () => {
    const day = new Date().toISOString().slice(0, 10);
    await stop();
    const state = JSON.parse(fs.readFileSync(`${dir}/billing.json`, 'utf8'));
    state.accounts[NEW].overheard = { day, row: 150, total: 150 };
    fs.writeFileSync(`${dir}/billing.json`, JSON.stringify(state));
    await start();
    const before = [asked, (await me(NEW)).credits];
    const quiet = await ask(NEW, { text: QUIET, maxCredits: 1 });
    assert.deepEqual([quiet.status, quiet.body.addressed, quiet.body.say], [200, false, '']);
    assert.deepEqual([asked, (await me(NEW)).credits], before, 'ни вызова, ни списания');
    // Назвали по имени или написали — приложение не присылает «ignore».
    const named = await ask(NEW, { maxCredits: 1, capabilities: ['results'] });
    assert.match(named.body.say, /Ответ номер/);
    assert.equal((await ask(NEW, { maxCredits: 1 })).body.addressed, true, 'и дальше слушает как обычно');
  });

  await t.test('перевод пожеланий к картинке — часть рендера: ни вопросов дня, ни кредитов', async () => {
    const before = await me(POOR);
    const r = await post(POOR, '/v1/ai/chat', { tier: 'helper', purpose: 'prompt', maxCredits: 0, system: 'не та подсказка', messages: [{ role: 'user', text: 'больше дерева' }] });
    assert.equal(r.status, 200);
    assert.match(r.body.text, /Ответ номер/);
    assert.deepEqual([(await me(POOR)).question, (await me(POOR)).credits], [before.question, before.credits]);
  });

  await t.test('пустой дизайн: второй заход бесплатный, без права — вопрос о цене; не вышло — кредиты назад', async () => {
    const design = (extra) => post(OLD, '/v1/ai/json', { name: 'design_proposal', schema: { type: 'object' }, messages: [{ role: 'user', text: 'кухня' }], ...extra });
    const credits = async () => (await me(OLD)).credits;
    const start = await credits();
    assert.equal((await design({ requestKey: 'e1', maxCredits: 50 })).status, 200);
    const paid = await credits();
    assert.ok(paid < start);
    assert.equal((await design({ requestKey: 'e2', parentKey: 'e1', maxCredits: 0 })).status, 200, 'второй заход');
    assert.equal((await design({ requestKey: 'e2', parentKey: 'e1', maxCredits: 0 })).status, 200, 'его повтор');
    assert.equal(await credits(), paid);
    assert.deepEqual((({ status, body }) => [status, body.code])(await design({ requestKey: 'e3', parentKey: 'e1', maxCredits: 0 })), [402, 'ask_pay'], 'третий — уже платный');
    const back = await post(OLD, '/v1/ai/json/reject', { requestKey: 'e1' });
    assert.deepEqual([back.status, back.body.refundedCredits, back.body.balance], [200, start - paid, start]);
    assert.equal((await post(OLD, '/v1/ai/json/reject', { requestKey: 'e1' })).body.reason, 'already');
    assert.equal(await credits(), start);
  });

  await t.test('автопродление: ответ — тот же баланс, с ценами и бесплатными вопросами', async () => {
    const r = await post(OLD, '/v1/billing/autopay', { on: false });
    const full = await (await fetch(`http://127.0.0.1:${PORT}/v1/billing/me`, { headers: { 'X-Install-ID': OLD, 'X-App-Pricing': '2' } })).json();
    assert.deepEqual([r.body.question, Boolean(r.body.pricing)], [full.question, true]);
  });

  await t.test('кредитов нет — 402 с ценой и остатком', async () => {
    for (let i = 0; i < 2; i += 1) await ask(POOR, { maxCredits: 0 });
    const r = await ask(POOR, { maxCredits: 0 });
    assert.deepEqual([r.status, r.body.code, r.body.price, r.body.balance], [402, 'no_credits', 1, 0]);
  });
});
