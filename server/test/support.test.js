import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'support-'));
process.env.BILLING_ENABLED = '1';
process.env.TELEGRAM_BOT_TOKEN = 'test-token';
process.env.TELEGRAM_CHAT_ID = '42';
process.env.SUPPORT_POLL = 'off';
process.env.SUPPORT_TELEGRAM = 'full';
const billing = await import('../src/billing.js');
const support = await import('../src/support.js');
const ID = '00000000-0000-4000-8000-000000000077';

const sent = [];
let nextMessageId = 500;
globalThis.fetch = async (url, options) => {
  const body = options?.body instanceof FormData ? Object.fromEntries([...options.body.entries()].filter(([k]) => k !== 'photo')) : JSON.parse(options.body);
  sent.push({ url: String(url), body });
  return new Response(JSON.stringify({ ok: true, result: { message_id: ++nextMessageId } }), { status: 200 });
};

test('обращение уходит менеджеру с аккаунтом и балансом, ответ менеджера приходит в приложение', async () => {
  billing.reset(); support.reset();
  billing.account(ID, '7.7.7.7', { attested: true });
  billing.charge(ID, 'json');
  const ticket = await support.create(ID, { topic: 'paid', feature: 'Дизайн‑проект комнаты', text: 'Оплатил дизайн, а картинки нет', appVersion: '1.4' });
  assert.equal(ticket.topicTitle, 'Оплатил, но не получил результат');
  const first = sent.at(-1).body.text;
  assert.match(first, /Обращение №1001/);
  assert.match(first, new RegExp(billing.codeFor(ID)));
  assert.match(first, /баланс 3 кр\./);
  assert.match(first, /charge json -?9|json/);

  // Менеджер отвечает ответом на сообщение бота.
  assert.equal(await support.managerMessage({ message_id: 900, chat: { id: 42 }, reply_to_message: { message_id: 501 }, text: 'Проверим за 10 минут' }), true);
  let [mine] = support.list(ID).tickets;
  assert.equal(mine.status, 'answered');
  assert.equal(mine.messages.at(-1).from, 'manager');
  assert.equal(mine.messages.at(-1).text, 'Проверим за 10 минут');

  // Компенсация и закрытие.
  await support.managerMessage({ message_id: 901, chat: { id: 42 }, reply_to_message: { message_id: 900 }, text: '/кредиты 7' });
  assert.equal(billing.account(ID).credits, 10);
  await support.managerMessage({ message_id: 902, chat: { id: 42 }, reply_to_message: { message_id: 501 }, text: '/закрыть' });
  [mine] = support.list(ID).tickets;
  assert.equal(mine.status, 'closed');

  // Человек пишет снова — обращение открывается.
  mine = await support.reply(ID, mine.id, { text: 'Картинка пришла, спасибо' });
  assert.equal(mine.status, 'open');
  assert.match(sent.at(-1).body.text, /№1001/);
});

test('чужое обращение и чужой чат не принимаются; лимит 5 обращений в сутки', async () => {
  support.reset();
  const t = await support.create(ID, { topic: 'broken', text: 'Не открывается обмер' });
  await assert.rejects(support.reply('00000000-0000-4000-8000-000000000078', t.id, { text: 'чужое' }), (e) => e.status === 404);
  assert.equal(await support.managerMessage({ message_id: 1, chat: { id: 13 }, reply_to_message: { message_id: nextMessageId }, text: 'не тот чат' }), false);
  for (let i = 0; i < 4; i += 1) await support.create(ID, { topic: 'other', text: `вопрос ${i}` });
  await assert.rejects(support.create(ID, { topic: 'other', text: 'шестой' }), (e) => e.status === 429);
  await assert.rejects(support.create(ID, { text: '' }), (e) => e.status === 400);
});

test('ссылка для подрядчика: страница открывается, картинки отдаются, мусор отклоняется', async () => {
  const shares = await import('../src/shares.js');
  const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8]), Buffer.alloc(200, 1)]).toString('base64');
  const made = shares.create(ID, { title: 'Дача <b>', text: 'СМЕТА · СОЧИ\nИтого 100 ₽ https://example.com/x', images: [jpeg, 'bm90LWpwZWc='] });
  assert.match(made.id, /^[A-Za-z0-9_-]{12}$/);
  const page = shares.page(made.id);
  assert.match(page, /Дача &lt;b&gt;/);
  assert.match(page, /<h2>СМЕТА · СОЧИ<\/h2>/);
  assert.match(page, /href="https:\/\/example.com\/x"/);
  assert.ok(shares.image(made.id, 0));
  assert.equal(shares.image(made.id, 1), null); // не JPEG — не сохранён
  assert.equal(shares.page('../../etc/pa'), null);
  assert.throws(() => shares.create(ID, { text: '' }), (e) => e.status === 400);
});

test('совместный доступ: код, вход второго человека, конфликт версий, выход', async () => {
  const sync = await import('../src/object-sync.js');
  const OTHER = '00000000-0000-4000-8000-000000000099';
  const made = sync.share(ID, { workspace: { id: 'w1', tasks: [] } });
  assert.match(made.code, /^[A-HJ-NP-Z2-9]{8}$/);
  const joined = sync.get(OTHER, made.code);
  assert.equal(joined.version, 1);
  assert.equal(joined.members, 2);
  assert.equal(sync.put(OTHER, made.code, { baseVersion: 1, workspace: { id: 'w1', tasks: [{ id: 't' }] } }).version, 2);
  const stale = sync.put(ID, made.code, { baseVersion: 1, workspace: { id: 'w1', tasks: [] } });
  assert.equal(stale.conflict, true);
  assert.equal(stale.workspace.tasks.length, 1);
  assert.throws(() => sync.put('00000000-0000-4000-8000-000000000098', made.code, { baseVersion: 2, workspace: { id: 'w1' } }), (e) => e.status === 403);
  assert.throws(() => sync.get(ID, 'BAD'), (e) => e.status === 404);
  assert.equal(sync.leave(ID, made.code).deleted, true);
});

test('солнце: PVGIS по скатам, округление, кеш и проверка входа', async () => {
  const { solar } = await import('../src/solar.js');
  const calls = [];
  const saved = globalThis.fetch;
  globalThis.fetch = async (url) => {
    calls.push(String(url));
    return new Response(JSON.stringify({ inputs: { meteo_data: { radiation_db: 'PVGIS-SARAH3' } },
      outputs: { totals: { fixed: { E_y: 968.5 } }, monthly: { fixed: Array.from({ length: 12 }, (_, i) => ({ E_m: 50 + i })) } } }), { status: 200 });
  };
  try {
    const r = await solar({ lat: 55.751, lon: 37.618, facets: [{ tilt: 36.9, azimuth: 181 }, { tilt: 36.9, azimuth: 1 }] }, '1.1.1.1');
    assert.equal(r.facets.length, 2);
    assert.equal(r.facets[0].tilt, 35); assert.equal(r.facets[0].azimuth, 180);
    assert.equal(r.facets[0].kwhPerKWp, 969);
    assert.equal(r.facets[0].monthly.length, 12);
    assert.match(calls[0], /aspect=0&/);    // юг → aspect 0
    assert.match(calls[1], /aspect=-180&/); // север → aspect −180
    await solar({ lat: 55.751, lon: 37.618, facets: [{ tilt: 35, azimuth: 180 }] }, '1.1.1.1');
    assert.equal(calls.length, 2); // из кеша
    await assert.rejects(solar({ lat: 'x', lon: 1, facets: [{}] }, '1.1.1.1'), (e) => e.status === 400);
  } finally { globalThis.fetch = saved; }
});

test('тендер: смета → предложения подрядчиков → выбор → приёмка в рейтинг по замерам', async () => {
  const t = await import('../src/tenders.js');
  const OWNER = '00000000-0000-4000-8000-0000000000a1';
  const made = t.create(OWNER, { title: 'Фасад и кровля', city: 'Сочи', lines: [
    { name: 'Монтаж металлочерепицы', unit: 'м²', quantity: 120, market: 450 },
    { name: 'Водосток', unit: 'пог. м', quantity: 22 }, { name: '', unit: 'шт', quantity: 1 }] });
  assert.match(made.id, /^[A-Za-z0-9_-]{12}$/);
  assert.match(t.page(made.id), /Монтаж металлочерепицы/);
  assert.doesNotMatch(t.page(made.id), /450/); // рынок подрядчику не показываем
  const form = (o) => new URLSearchParams(o);
  const a = await t.bid(made.id, form({ name: 'Бригада А', phone: '8 (918) 000-11-22', p0: '500', p1: '800', days: '14' }), '1.1.1.1');
  assert.equal(a.total, 120 * 500 + 22 * 800);
  await t.bid(made.id, form({ name: 'Бригада Б', phone: '+7 918 000-33-44', p0: '430' }), '1.1.1.2');
  // Тот же мастер (ключ его страницы) отправил ещё раз — обновляет предложение, а не добавляет второе.
  await t.bid(made.id, form({ name: 'Бригада А', phone: '+79180001122', p0: '480', p1: '800', key: a.key }), '1.1.1.1');
  let view = t.get(OWNER, made.id);
  assert.equal(view.bids.length, 2);
  assert.equal(view.bids.find((b) => b.name === 'Бригада А').total, 120 * 480 + 22 * 800);
  await assert.rejects(() => t.bid(made.id, form({ name: 'X', phone: '123', p0: '1' }), '1.1.1.3'), (e) => e.status === 400);
  assert.throws(() => t.get('00000000-0000-4000-8000-0000000000a2', made.id), (e) => e.status === 404);
  assert.throws(() => t.review(OWNER, made.id, { checks: 5, ok: 5 }), (e) => e.status === 400); // победитель не выбран
  const winner = view.bids.find((b) => b.name === 'Бригада А');
  view = t.choose(OWNER, made.id, winner.id);
  assert.equal(view.winner, winner.id);
  await assert.rejects(() => t.bid(made.id, form({ name: 'В', phone: '+79180005566', p0: '1', p1: '1' }), '1.1.1.4'), (e) => e.status === 409);
  // Приёмка — не раньше чем через TENDER_REVIEW_DAYS (7) дней после выбора подрядчика.
  assert.throws(() => t.review(OWNER, made.id, { checks: 12, ok: 11, defects: 1 }), (e) => e.status === 409);
  // Без согласия заказчика (publish) приёмка — в рейтинг, но не на открытую страницу подрядчика.
  let r = t.review(OWNER, made.id, { checks: 12, ok: 11, defects: 1 }, Date.now() + 8 * 86_400_000);
  assert.equal(r.rating.checks, 12); assert.equal(r.rating.ok, 11);
  assert.throws(() => t.contractorPage(winner.contractorId), (e) => e.status === 404);
  r = t.review(OWNER, made.id, { checks: 12, ok: 11, defects: 1, publish: true }, Date.now() + 8 * 86_400_000);
  assert.match(t.contractorPage(winner.contractorId), /92 % проверок в норме/);
  assert.equal(t.list(OWNER).tenders.length, 1);
  assert.equal(t.get(OWNER, made.id).bids.find((b) => b.id === winner.id).rating.objects, 1);
});

test('по умолчанию в Telegram — только номер обращения и экран; текст и фото — на странице менеджера', async () => {
  billing.reset(); support.reset();
  delete process.env.SUPPORT_TELEGRAM;
  process.env.SUPPORT_ADMIN_KEY = 'admin-key-for-tests-1';
  try {
    const jpeg = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3]).toString('base64');
    const ticket = await support.create(ID, { topic: 'broken', screen: 'Обмер', text: 'Мой телефон 89161234567, не работает', photo: jpeg, contact: 'me@example.com' });
    const note = sent.at(-1);
    assert.match(note.url, /sendMessage/);
    assert.equal(note.body.text.split('\n')[0], `🆘 Обращение №${ticket.number} · экран «Обмер»`);
    assert.doesNotMatch(note.body.text, /89161234567|example\.com|баланс|не работает/);
    await support.reply(ID, ticket.id, { text: 'ещё подробности' });
    assert.equal(sent.at(-1).body.text, `💬 Обращение №${ticket.number}: новое сообщение`);

    const req = (password) => ({ headers: { authorization: 'Basic ' + Buffer.from(`m:${password}`).toString('base64') } });
    assert.equal((await support.admin(req('wrong'), '/support/admin', '1.1.1.1')).status, 401);
    const list = await support.admin(req('admin-key-for-tests-1'), '/support/admin', '1.1.1.2');
    assert.equal(list.status, 200);
    assert.match(list.body, new RegExp(`№${ticket.number}`));
    const page = await support.admin(req('admin-key-for-tests-1'), `/support/admin/${ticket.number}`, '1.1.1.2');
    assert.match(page.body, /89161234567/);
    const img = /src="(\/support\/admin\/\d+\/photo\/[^"]+)"/.exec(page.body)[1];
    const photo = await support.admin(req('admin-key-for-tests-1'), img, '1.1.1.2');
    assert.equal(photo.headers['Content-Type'], 'image/jpeg');

    // Ответ со страницы: без верного токена не уходит.
    const token = /name="token" value="([0-9a-f]+)"/.exec(page.body)[1];
    await support.admin(req('admin-key-for-tests-1'), `/support/admin/${ticket.number}`, '1.1.1.2', new URLSearchParams({ token: 'x', text: 'чужое' }));
    assert.equal(support.list(ID).tickets[0].messages.at(-1).text, 'ещё подробности');
    await support.admin(req('admin-key-for-tests-1'), `/support/admin/${ticket.number}`, '1.1.1.2', new URLSearchParams({ token, text: 'Починили' }));
    const [mine] = support.list(ID).tickets;
    assert.equal(mine.messages.at(-1).text, 'Починили');
    assert.equal(mine.status, 'answered');
  } finally {
    process.env.SUPPORT_TELEGRAM = 'full';
    delete process.env.SUPPORT_ADMIN_KEY;
  }
});
