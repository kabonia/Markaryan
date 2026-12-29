import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { freePort } from './with-server.js';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'billing-history-'));
process.env.BILLING_ENABLED = '1';
const billing = await import('../src/billing.js');
const ID = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const ledger = () => path.join(config.dataDir, 'billing-ledger.log');
const fresh = () => { billing.reset(); fs.rmSync(ledger(), { force: true }); };
const byId = (rows, id) => rows.find((r) => r.id === id);

test('история: списание несёт что куплено и ссылку, готово — «Готово», сбой — «Не завершено», возврат по номеру операции', () => {
  fresh();
  const me = ID(1);
  billing.compensate(me, 60, 'support-1');
  // Кадр 360° по ключу задачи приложения — готов.
  const pano = billing.chargeCall(me, 'imageEdit', { resolution: '4K' }, '', { ref: 'live360:abc:2:pano' });
  assert.ok(pano.op && pano.ref === 'live360:abc:2:pano');
  billing.settle(me, 'imageEdit', {}, 0, 0, pano);
  // Кадр прогулки — сбой, вернули всё.
  const frame = billing.chargeCall(me, 'imageEdit', {}, '', { ref: 'walk:k:3' });
  // Ещё один кадр того же вида после — возврат всё равно находит свою операцию по номеру.
  const other = billing.chargeCall(me, 'imageEdit', {}, '', { ref: 'walk:k:4' });
  billing.refund(me, 'imageEdit', frame.credits, { op: frame.op });
  // Смета — ссылка на задание появляется после списания.
  const smeta = billing.chargeCall(me, 'smeta', { pages: 3 });
  billing.link(me, smeta.op, 'job-123', { title: 'Квартира на Ленина' });
  billing.refund(me, 'smeta', smeta.credits, { costUsd: 0.2, op: smeta.op });

  const { operations, month, balance } = billing.operations(me, { limit: 20 });
  assert.equal(balance, billing.account(me).credits);
  const p = byId(operations, pano.op);
  assert.equal(p.status, 'done');
  assert.equal(p.title, 'Фото 360°');
  assert.equal(p.feature, 'photo360', 'что это за работа — для названия, как на кнопке');
  assert.equal(p.subject, 'live360');
  assert.equal(p.credits, billing.PRICES.imageEdit);
  assert.deepEqual(p.units, { resolution: '4K' });
  const f = byId(operations, frame.op);
  assert.equal(f.status, 'failed');
  assert.equal(f.refunded, f.credits);
  assert.equal(f.net, 0);
  assert.equal(f.ref, 'walk:k:3');
  // Тот, что ещё рисуется, — «идёт».
  assert.equal(byId(operations, other.op).status, 'running');
  const s = byId(operations, smeta.op);
  assert.equal(s.status, 'partly_refunded', 'ИИ успел потратить — вернули не всё');
  assert.equal(s.ref, 'job-123');
  assert.equal(s.title, 'Квартира на Ленина');
  assert.ok(s.refunded > 0 && s.refunded < s.credits);
  const support = operations.find((r) => r.kind === 'support');
  assert.equal(support.type, 'topup');
  assert.equal(support.credits, 60);
  // Новые первыми; итоги месяца сходятся со строками.
  assert.deepEqual(operations.map((r) => r.at), [...operations.map((r) => r.at)].sort().reverse());
  assert.equal(month.returned, operations.filter((r) => r.type === 'spend').reduce((t, r) => t + r.refunded, 0));
  assert.equal(month.spent, operations.filter((r) => r.type === 'spend').reduce((t, r) => t + r.net, 0));
  assert.equal(month.added, 60);
  // Чужие операции не видны.
  assert.deepEqual(billing.operations(ID(2)).operations, []);
});

test('история: пакет и его возврат, сверка по факту, покупка и её возврат', () => {
  fresh();
  const me = ID(3);
  billing.grant(me, 'pack_smeta', 'appstore', 'tx-pack');
  billing.grant(me, 'credits_100', 'appstore', 'tx-100');
  const fromPack = billing.chargeCall(me, 'smeta', { pages: 1 });
  assert.ok(fromPack.pack);
  billing.refund(me, 'smeta', fromPack.credits, { op: fromPack.op });
  // Цена по размеру задачи: вышло дешевле — разница назад, операция готова.
  const units = { v2: true, credits: 7 };
  const chat = billing.chargeCall(me, 'json', units, '', { ref: 'design-1' });
  billing.settle(me, 'json', units, 0.01, chat.extraCredits, chat);
  billing.revoke('tx-100', 'appstore');

  const { operations } = billing.operations(me);
  const pack = byId(operations, fromPack.op);
  assert.equal(pack.status, 'failed');
  assert.deepEqual(pack.pack, { smeta: 1 });
  const design = byId(operations, chat.op);
  assert.equal(design.status, 'done');
  assert.ok(design.refunded > 0, 'вернулась разница оценки и факта');
  assert.equal(design.net, design.credits - design.refunded);
  const bought = operations.filter((r) => r.kind === 'purchase');
  assert.equal(bought.length, 2);
  assert.ok(bought.some((r) => r.product === 'pack_smeta' && r.packGrants?.smeta === 1));
  const revoked = operations.find((r) => r.kind === 'revoke');
  assert.equal(revoked.status, 'refunded');
  assert.equal(revoked.credits, -100);
});

test('история: помощник одной строкой за день, бесплатно; время выходит — «Готово»', () => {
  fresh();
  const me = ID(4);
  for (let i = 0; i < 5; i++) {
    const paid = billing.chargeCall(me, 'helper', {});
    assert.ok(paid.free);
    billing.settle(me, 'helper', {}, 0, 0, paid);
  }
  billing.compensate(me, 10, 'support-2');
  const photo = billing.chargeCall(me, 'photo3d', {}, '', { ref: 'job-3d' });
  const later = Date.now() + 2 * 3_600_000;
  const { operations } = billing.operations(me, { now: later });
  const helper = operations.filter((r) => r.kind === 'helper');
  assert.equal(helper.length, 1);
  assert.equal(helper[0].count, 5);
  assert.equal(helper[0].free, true);
  assert.equal(helper[0].credits, 0);
  assert.equal(byId(operations, photo.op).status, 'done', 'задание видеокарты без возврата за 2 часа — выполнено');
  assert.equal(billing.operations(me).operations.find((r) => r.id === photo.op).status, 'running');
});

test('история: вопросы текстом и голосом — одна строка за день; фраза не к Нике не считается', () => {
  fresh();
  const me = ID(8);
  billing.account(me, '', { attested: true });
  for (const kind of ['helper', 'assistant', 'assistant']) billing.settle(me, kind, {}, 0, 0, billing.chargeCall(me, kind, {}));
  const aside = billing.chargeCall(me, 'assistant', {});
  billing.settle(me, 'assistant', {}, 0, 0, aside);
  assert.equal(billing.unanswered(me, aside.op), true);
  assert.equal(billing.unanswered(me, aside.op), false, 'второй раз не возвращается');
  assert.equal(billing.question(me).used, 3);
  const rows = billing.operations(me, { now: Date.now() + 61_000 }).operations.filter((r) => r.type === 'spend');
  assert.equal(rows.length, 1);
  assert.equal(rows[0].count, 3);
  assert.equal(rows[0].title, 'Вопросы Нике');
  // Строка — о всех вопросах дня: ключ последнего из них к ней не относится.
  billing.settle(me, 'helper', {}, 0, 0, billing.chargeCall(me, 'helper', {}, '', { ref: 'k-9' }));
  const day = billing.operations(me, { now: Date.now() + 61_000 }).operations.find((r) => r.type === 'spend');
  assert.deepEqual([day.count, day.ref, day.feature], [4, undefined, undefined]);
});

test('история: голос — не операция; строкой остаётся только озвучка прежних версий, за которую платили', () => {
  fresh();
  const me = ID(10), day = (n, m = 0) => new Date(Date.parse('2026-11-10T10:00:00Z') + n * 86_400_000 + m * 60_000).toISOString();
  // Журнал прежнего сервера: рендер, дальше неделя разговоров — каждая фраза своей строкой, две из них за кредит.
  const lines = [{ at: day(0), type: 'charge', kind: 'imageEdit', credits: -2, balance: 50, op: 'frame' }, { at: day(0, 1), type: 'done', kind: 'imageEdit', op: 'frame' }];
  for (let i = 0; i < 280; i += 1) lines.push({ at: day(1 + i % 7, i), type: 'free', kind: 'tts', credits: 0, op: `v${i}`, live: true });
  for (const op of ['p1', 'p2']) lines.push({ at: day(3, 300), type: 'charge', kind: 'tts', credits: -1, balance: 49, op });
  lines.push({ at: day(4, 300), type: 'free', kind: 'tts', credits: 0, op: 'lost' }, { at: day(4, 301), type: 'refund', kind: 'tts', credits: 0, op: 'lost' });
  lines.sort((a, b) => a.at.localeCompare(b.at));
  fs.mkdirSync(config.dataDir, { recursive: true });
  fs.writeFileSync(ledger(), `${lines.map((l) => JSON.stringify({ installId: me, ...l })).join('\n')}\n`);
  const seen = [];
  for (let before, page = 0; page < 9; page += 1) {
    const answer = billing.operations(me, { limit: 1, before, now: Date.parse('2026-12-23T00:00:00Z') });
    seen.push(...answer.operations);
    if (!answer.next) break;
    before = answer.next;
  }
  assert.deepEqual(seen.map((r) => [r.title, r.credits, r.status]), [['Голос Ники', 2, 'done'], ['Рендер', 2, 'done']], 'и прежние операции находятся за неделей разговоров');
  // Сборки до 285 подписывают под голосом его цену: ноль, а не «1 кредит», который они берут без ответа сервера.
  assert.equal(billing.me(me).prices.tts, 0);
  assert.equal(billing.price('tts'), 0);
});

test('история: платная работа называется тем же словом, что на кнопке', () => {
  fresh();
  const me = ID(9);
  billing.compensate(me, 100, 'support-9');
  const row = (kind, options) => { const paid = billing.chargeCall(me, kind, {}, '', options); return byId(billing.operations(me).operations, paid.op); };
  const plan = row('json', { feature: billing.TOOL_FEATURES.floor_plan, ref: 'k1' });
  assert.deepEqual([plan.feature, plan.title], ['planPhoto', 'План по фото']);
  assert.equal(row('json', { feature: billing.TOOL_FEATURES.design_proposal }).title, 'Дизайн комнаты');
  assert.equal(row('vision', { feature: billing.TOOL_FEATURES.receipt }).title, 'Снять чек');
  assert.equal(row('vision', { feature: billing.TOOL_FEATURES.trouble }).title, 'Вопрос с фото');
  // Поиск цен внутри проверки сметы — та же работа; сам по себе — «Цены материалов».
  assert.deepEqual(['quote:7f:1a', 'prices:7f:1a'].map((ref) => row('priceEstimate', { ref }).title), ['Проверить смету мастера', 'Цены материалов']);
  assert.equal(row('imageEdit', { ref: 'photodesign:ab:0' }).title, 'Дизайн по фото');
  assert.equal(row('imageEdit', { ref: 'render:x:1' }).title, 'Рендер');
  // Неизвестное слово в журнал не попадает; старые записи без пометки — по виду.
  const odd = row('vision', { feature: 'что-то своё' });
  assert.deepEqual([odd.feature, odd.title], [undefined, 'Разбор фото']);
});

test('история: страницы по `before`, старые записи без номера, русские буквы на стыке кусков чтения', () => {
  fresh();
  const me = ID(5);
  const start = Date.parse('2026-11-01T10:00:00Z');
  const lines = [];
  // 45 списаний в разные дни + старый возврат без номера операции (журнал до 06.12).
  for (let i = 0; i < 45; i++) {
    const at = new Date(start + i * 3_600_000 * 7).toISOString();
    lines.push({ at, installId: me, type: 'charge', kind: 'vision', credits: -3, balance: 100, title: 'Разбор фото — ванная' });
    if (i === 10) lines.push({ at: new Date(start + i * 3_600_000 * 7 + 60_000).toISOString(), installId: me, type: 'refund', kind: 'vision', credits: 3, kept: 0, balance: 100 });
    // Чужие записи с русским текстом: журнал больше куска чтения (256 КБ), строки режутся посреди букв.
    for (let k = 0; k < 120; k++) lines.push({ at, installId: ID(6), type: 'charge', kind: 'chat', credits: -2, balance: 5, title: 'Вопрос про плитку и затирку №'.repeat(1 + (k % 3)) });
  }
  fs.mkdirSync(config.dataDir, { recursive: true });
  fs.writeFileSync(ledger(), `${lines.map((l) => JSON.stringify(l)).join('\n')}\n`);
  const seen = [];
  let before;
  for (let page = 0; page < 10; page++) {
    const answer = billing.operations(me, { limit: 20, before, now: Date.parse('2026-12-06T00:00:00Z') });
    seen.push(...answer.operations);
    if (!answer.next) break;
    before = answer.next;
  }
  assert.equal(seen.length, 45);
  assert.equal(new Set(seen.map((r) => r.id)).size, 45, 'без повторов между страницами');
  const failed = seen.filter((r) => r.status === 'failed');
  assert.equal(failed.length, 1, 'старый возврат нашёл своё списание');
  assert.equal(failed[0].at, new Date(start + 10 * 3_600_000 * 7).toISOString());
  assert.ok(fs.statSync(ledger()).size > 3 * 256 * 1024);
  assert.ok(seen.every((r) => r.title === 'Разбор фото — ванная'));
});

test('GET /v1/billing/history: ответ сервера', async (t) => {
  const PORT = await freePort();
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'billing-history-http-'));
  const child = spawn(process.execPath, ['src/index.js'], { env: { ...process.env, PORT: String(PORT), DATA_DIR: dir, BILLING_ENABLED: '1', GIGACHAT_AUTH_KEY: '', YANDEX_API_KEY: '', OPENROUTER_API_KEY: '', APP_TOKEN: '' }, stdio: 'pipe' });
  t.after(() => { child.kill('SIGKILL'); fs.rmSync(dir, { recursive: true, force: true }); });
  await new Promise((resolve) => child.stdout.once('data', resolve));
  const headers = { 'X-Install-ID': '0123456789abcdef0123' };
  const answer = await fetch(`http://127.0.0.1:${PORT}/v1/billing/history?limit=5`, { headers });
  assert.equal(answer.status, 200);
  const body = await answer.json();
  assert.ok(Array.isArray(body.operations));
  assert.equal(body.next, null);
  assert.equal(typeof body.month.spent, 'number');
});
