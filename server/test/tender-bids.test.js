// Запрос цен: своё предложение меняет только тот, кто его прислал; пределы; введённое не теряется; старые убираются сами.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { startServer, install } from './with-server.js';

const OWNER = install(1);
const LINES = [{ name: 'Штукатурка стен', unit: 'м²', quantity: 100, market: 600 }, { name: 'Стяжка', unit: 'м²', quantity: 40 }];
const totals = (tender) => tender.bids.map((b) => b.total).sort((a, b) => a - b);

/** Браузер мастера: помнит cookie и шлёт форму вместе со скрытыми полями, как обычный телефон. */
function browser(server, address) {
  const jar = new Map();
  const keep = (r) => { for (const c of r.headers.getSetCookie()) { const [pair] = c.split(';'); const at = pair.indexOf('='); jar.set(pair.slice(0, at), pair.slice(at + 1)); } return r; };
  const headers = () => ({ 'X-Forwarded-For': address, ...(jar.size ? { Cookie: [...jar].map(([k, v]) => `${k}=${v}`).join('; ') } : {}) });
  const open = async (link) => {
    const r = keep(await fetch(link.startsWith('http') ? link : server.base + link, { headers: headers(), redirect: 'manual' }));
    return { status: r.status, location: r.headers.get('location'), html: await r.text() };
  };
  const post = async (link, fields) => {
    const r = keep(await fetch(server.base + link, { method: 'POST', headers: headers(), body: new URLSearchParams(fields), redirect: 'manual' }));
    return { status: r.status, html: await r.text() };
  };
  const hidden = (html) => [...(/<form[\s\S]*?<\/form>/.exec(html)?.[0] || '').matchAll(/<input type="hidden" name="([^"]+)" value="([^"]*)"/g)].map((m) => [m[1], m[2]]);
  const send = async (id, fields, link = `/t/${id}`) => post(`/t/${id}`, [...hidden((await open(link)).html), ...Object.entries(fields)]);
  return { open, post, send, hidden, jar };
}
const linkOf = (html) => /id="link" value="([^"]+)"/.exec(html)[1];
const start = async (t, { env = {}, files = {} } = {}) => {
  const server = await startServer(t, { env: { ATTEST_MODE: 'off', ...env }, files });
  const create = async (body = {}) => (await server.api(OWNER, 'POST', '/v1/tenders', { title: 'Квартира', city: 'Сочи', lines: LINES, ...body })).body.id;
  const view = async (id, headers) => (await server.api(OWNER, 'GET', `/v1/tenders/${id}`, undefined, headers)).body;
  return { server, create, view };
};
const offer = (o = {}) => ({ name: 'Иван', phone: '+7 918 000-11-22', p0: '550', p1: '700', ...o });

test('второе предложение с тем же телефоном от другого человека — отдельное, заказчик видит оба; своё — меняется', async (t) => {
  const { server, create, view } = await start(t);
  const id = await create();
  const master = browser(server, '5.5.5.1'), other = browser(server, '5.5.5.2');
  await master.send(id, offer({ days: '12', comment: 'С материалом [своим]' }));
  await other.send(id, offer({ phone: '8 918 000 11 22', p0: '1500', p1: '2000', days: '40' }));
  let tender = await view(id);
  assert.deepEqual(totals(tender), [83_000, 230_000]);
  // Заказчик понимает, что номер общий: и по полю, и по тексту (его видит и прежняя версия приложения).
  assert.ok(tender.bids.every((b) => b.samePhone === 2 && b.phoneConfirmed === false && /\[Примечание приложения: с этим телефоном/.test(b.comment)));
  assert.match(tender.bids[0].comment, /^С материалом \(своим\) \[Примечание/, 'скобки примечания — только у приложения');
  assert.match((await view(id, { 'X-App-Language': 'en-US' })).bids[0].comment, /\[App note: another offer/);

  // Мастер меняет своё: заменяется только оно, второе не трогается.
  const page = await master.open(`/t/${id}`);
  assert.match(page.html, /Ваше предложение от/);
  assert.match(page.html, /name="p0" value="550"/);
  const first = tender.bids.find((b) => b.total === 83_000).id;
  const again = await master.send(id, offer({ p0: '500', days: '12' }));
  assert.match(again.html, /Предложение обновлено/);
  tender = await view(id);
  assert.deepEqual(totals(tender), [78_000, 230_000]);
  // Прежний номер предложения выбрать нельзя: цены уже другие.
  const stale = await server.api(OWNER, 'POST', `/v1/tenders/${id}/choose`, { bidId: first });
  assert.equal(stale.status, 409);
  assert.match(stale.body.error, /изменил/);
  const chosen = await server.api(OWNER, 'POST', `/v1/tenders/${id}/choose`, { bidId: tender.bids.find((b) => b.total === 78_000).id });
  assert.equal(chosen.status, 200);
  assert.equal(chosen.body.closed, true);

  // Служебное — отпечатки, прежние номера — в приложение не уходит.
  assert.deepEqual(Object.keys(tender.bids[0]).sort(), ['at', 'comment', 'company', 'contractorId', 'contractorUrl', 'days', 'id', 'missing', 'name', 'phone', 'phoneConfirmed',
    'prices', 'rating', 'samePhone', 'start', 'total', 'trades', 'warrantyMonths', 'works']);
});

test('двойное нажатие и повтор без изменений — то же предложение; личная ссылка открывает своё с другого телефона', async (t) => {
  const { server, create, view } = await start(t);
  const id = await create();
  const master = browser(server, '5.5.6.1');
  const fields = [...master.hidden((await master.open(`/t/${id}`)).html), ...Object.entries(offer())];
  const [one, two] = await Promise.all([master.post(`/t/${id}`, fields), master.post(`/t/${id}`, fields)]);
  assert.equal(one.status, 200); assert.equal(two.status, 200);
  let tender = await view(id);
  assert.equal(tender.bids.length, 1);
  const bidId = tender.bids[0].id;
  await master.send(id, offer());
  assert.equal((await view(id)).bids[0].id, bidId, 'ничего не изменилось — заказчик может выбирать то же');

  // Личная ссылка: ключ уходит из адреса в браузер, форма заполнена.
  const link = linkOf(one.html);
  assert.match(link, new RegExp(`/t/${id}\\?k=[A-Za-z]{24}$`));
  const tablet = browser(server, '5.5.6.9');
  const jump = await tablet.open(link);
  assert.equal(jump.status, 303);
  assert.equal(jump.location, `/t/${id}`);
  assert.match((await tablet.open(jump.location)).html, /name="p1" value="700"/);
  await tablet.send(id, offer({ p1: '650' }));
  tender = await view(id);
  assert.deepEqual(totals(tender), [81_000]);
  // Неизвестный ключ в адресе ничего не открывает и не запоминается.
  const guest = browser(server, '5.5.6.7');
  assert.equal((await guest.open(`/t/${id}?k=${'A'.repeat(24)}`)).status, 303);
  assert.equal(guest.jar.size, 0);

  // Сменил номер — прежняя ссылка это предложение больше не открывает, новая — открывает.
  const moved = await tablet.send(id, offer({ phone: '+7 918 000-33-44' }));
  assert.equal((await view(id)).bids.length, 1);
  assert.equal((await guest.open(link)).status, 303);
  assert.equal(guest.jar.size, 0);
  await guest.open(linkOf(moved.html));
  assert.equal(guest.jar.size, 1);

  // «Ещё одно, от другого мастера» — из того же браузера, отдельным предложением; убрать своё — тоже можно.
  await tablet.send(id, offer({ name: 'Пётр', phone: '+7 918 000-55-66', p0: '900' }), `/t/${id}?new=1`);
  assert.equal((await view(id)).bids.length, 2);
  const own = (await tablet.open(`/t/${id}`)).html;
  assert.match(own, /Убрать моё предложение/);
  assert.match((await tablet.post(`/t/${id}`, [...tablet.hidden(own), ['remove', '1']])).html, /предложение убрано/);
  assert.deepEqual((await view(id)).bids.map((b) => b.name), ['Иван']);
});

test('числа и слова — в разумных пределах; непонятное названо строкой, введённое остаётся в форме', async (t) => {
  const { server, create, view } = await start(t);
  const id = await create();
  const refused = async (fields, text, name) => {
    const r = await browser(server, '5.5.7.1').send(id, offer(fields));
    assert.equal(r.status, 400);
    assert.match(r.html, text);
    assert.match(r.html, new RegExp(`name="${name}"[^>]*aria-invalid="true"`), name);
    assert.match(r.html, /name="company" value="ООО &quot;Дом&quot;"/, 'остальное сохранено');
  };
  const company = 'ООО "Дом"';
  await refused({ company, p0: '9'.repeat(16) }, /слишком большая/, 'p0');
  await refused({ company, p1: 'договорная' }, /Цену за «Стяжка» напишите числом/, 'p1');
  await refused({ company, days: '9'.repeat(12) }, /числом дней/, 'days');
  await refused({ company, warranty: '2 года' }, /числом месяцев/, 'warranty');
  await refused({ company, phone: '123' }, /телефон полностью/, 'phone');
  assert.equal((await view(id)).bids.length, 0);

  await browser(server, '5.5.7.2').send(id, offer({ p0: '1 250,50 ₽', p1: '12.500', days: '14 дней', warranty: '24 мес.', comment: `${'а'.repeat(1499)}😀`, start: '2027-01-15', name: 'Иван\u202e' }));
  const [b] = (await view(id)).bids;
  assert.deepEqual(b.prices, [1250.5, 12_500]);
  assert.equal(b.total, 625_050);
  assert.deepEqual([b.days, b.warrantyMonths, b.start, b.name], [14, 24, '2027-01-15', 'Иван']);
  assert.ok(b.comment.isWellFormed());

  const big = await server.api(OWNER, 'POST', '/v1/tenders', { title: 'x', lines: [{ name: 'Песок', unit: 'м³', quantity: 1e300 }] });
  assert.equal(big.status, 400);
  assert.match(big.body.error, /Песок/);
});

test('испорченное предложение из старого файла не прячет весь список у заказчика', async (t) => {
  const bid = (o) => ({ id: 'old1', contractorId: 'AAAAAAAAAAAA', name: 'Старый', company: '', phone: '+79180000001', trades: [], prices: [500, 700], total: 78_000, missing: 0, days: 10, warrantyMonths: 12, start: null, comment: '', at: '2026-12-01T00:00:00.000Z', ...o });
  const tender = { id: 'TTTTTTTTTTTT', owner: OWNER, createdAt: '2026-12-01T00:00:00.000Z', title: 'Старый', city: 'Сочи', about: '', lines: LINES.map((l, i) => ({ i, ...l })), winner: null, closed: false,
    bids: [bid(), bid({ id: 'old2', contractorId: 'BBBBBBBBBBBB', prices: [1e200, 1], total: null, days: 1e300, warrantyMonths: 1e40, comment: 'x\ud83d' })] };
  const { server } = await start(t, { files: { 'tenders/TTTTTTTTTTTT.json': tender } });
  const { body } = await server.api(OWNER, 'GET', '/v1/tenders');
  const [good, bad] = body.tenders[0].bids;
  assert.deepEqual([good.total, good.missing, good.days, good.warrantyMonths], [78_000, 0, 10, 12]);
  assert.deepEqual([bad.total, bad.missing, bad.days, bad.warrantyMonths, bad.comment], [40, 1, null, null, 'x\ufffd']);
});

test('пределы: с одним телефоном и с одного адреса — несколько, не десятки; правка своего их не тратит', async (t) => {
  const { server, create, view } = await start(t);
  const id = await create();
  for (let i = 1; i <= 5; i += 1) assert.equal((await browser(server, `6.6.6.${i}`).send(id, offer({ p0: String(500 + i) }))).status, 200);
  const sixth = await browser(server, '6.6.6.99').send(id, offer());
  assert.equal(sixth.status, 409);
  assert.match(sixth.html, /уже прислали несколько/);
  assert.equal((await view(id)).bids.length, 5);

  const office = [];
  for (let i = 1; i <= 6; i += 1) { const one = browser(server, '7.7.7.7'); office.push(one); assert.equal((await one.send(id, offer({ phone: `+7918111000${i}` }))).status, 200); }
  assert.equal((await browser(server, '7.7.7.7').send(id, offer({ phone: '+79181110009' }))).status, 429);
  for (let i = 0; i < 12; i += 1) assert.equal((await office[0].send(id, offer({ phone: '+79181110001', p0: String(300 + i) }))).status, 200);
  assert.equal((await view(id)).bids.length, 11);
});

test('код из SMS: подтверждённый номер оставляет одно предложение, остальные с ним убираются', async (t) => {
  const { server, create, view } = await start(t, { env: { SMS_PROVIDER: 'log' } });
  const id = await create();
  const master = browser(server, '5.5.8.1');
  await browser(server, '5.5.8.2').send(id, offer({ p0: '9000' }));
  await browser(server, '5.5.8.3').send(id, offer({ phone: '+79180005555' }));
  const sent = await master.send(id, offer());
  assert.match(sent.html, /Подтвердите номер/);
  const key = /name="key" value="([A-Za-z]{24})"/.exec(sent.html)[1];
  const ask = await master.post(`/t/${id}/code`, { key });
  const request = /name="request" value="([^"]+)"/.exec(ask.html)[1];
  await new Promise((r) => setTimeout(r, 50));
  const code = /код для \+79180001122: (\d{6})/.exec(server.log)[1];
  assert.equal((await master.post('/verify', { request, code: code === '000000' ? '111111' : '000000' })).status, 400);
  assert.match((await master.post('/verify', { request, code })).html, /Номер подтверждён/);
  const tender = await view(id);
  assert.deepEqual(totals(tender), [83_000, 83_000]);
  const mine = tender.bids.find((b) => b.phone === '+79180001122');
  assert.equal(mine.phoneConfirmed, true);
  assert.equal(mine.comment, '');
  // Отметка — у этого номера: поменял цену — осталась, поменял номер — снята.
  await master.send(id, offer({ p0: '560' }));
  assert.equal((await view(id)).bids.find((b) => b.phone === '+79180001122').phoneConfirmed, true);
  await master.send(id, offer({ phone: '+79180007777' }));
  assert.equal((await view(id)).bids.find((b) => b.phone === '+79180007777').phoneConfirmed, false);
});

test('страница: закрытый запрос, ошибка и неизвестный адрес — со своим текстом и кодом ответа', async (t) => {
  const { server, create, view } = await start(t);
  const id = await create({ title: 'Дача <b>', about: 'Первый этаж\nБез лифта' });
  const master = browser(server, '5.5.9.1');
  const { html } = await master.open(`/t/${id}`);
  assert.match(html, /Дача &lt;b&gt;/);
  assert.match(html, /Первый этаж<br>Без лифта/);
  await master.send(id, offer());
  await server.api(OWNER, 'POST', `/v1/tenders/${id}/choose`, { bidId: (await view(id)).bids[0].id });
  const late = await browser(server, '5.5.9.2').send(id, offer({ phone: '+79180009999' }));
  assert.equal(late.status, 409);
  assert.match(late.html, /уже выбрал мастера/);
  assert.equal((await master.open('/t/AAAAAAAAAAAA')).status, 404);
  assert.equal((await master.open('/c/AAAAAAAAAAAA')).status, 404);
  const r = await fetch(`${server.base}/t/${id}`);
  assert.equal(r.headers.get('x-content-type-options'), 'nosniff');
  assert.equal(r.headers.get('referrer-policy'), 'same-origin');
  assert.match(r.headers.get('content-security-policy'), /frame-ancestors 'none'/);
});

test('цена на странице и на сервере читается одинаково', async () => {
  const { priceOf } = await import('../src/tender-pages.js');
  const cases = { '1200': 1200, ' 1 200,50 ₽': 1200.5, '1 200 руб.': 1200, '450р': 450, '12.500': 12_500, '12,500': 12_500, '1.250.000': 1_250_000, '0.5': 0.5, '0,500': 0.5, '99.90': 99.9, '0': 0 };
  for (const [text, value] of Object.entries(cases)) assert.equal(priceOf(text), value, text);
  assert.equal(priceOf(''), null);
  assert.equal(priceOf(null), null);
  for (const text of ['договорная', '1200-1500', '-5', '1e9', 'Infinity', '12..5', '1200/м2']) assert.ok(Number.isNaN(priceOf(text)), text);
});

test('тендеры: предел в сутки на установку, список — только свои, старые убираются', async () => {
  const { config } = await import('../src/config.js');
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'tenders-'));
  const tenders = await import('../src/tenders.js');
  const dir = path.join(config.dataDir, 'tenders');
  for (let i = 0; i < 20; i += 1) tenders.create(install(5), { title: `Т${i}`, lines: LINES });
  assert.throws(() => tenders.create(install(5), { title: 'Ещё', lines: LINES }), (e) => e.status === 429);
  const other = tenders.create(install(6), { title: 'Чужой', lines: LINES });
  assert.equal(tenders.list(install(5)).tenders.length, 20);
  assert.deepEqual(tenders.list(install(6)).tenders.map((x) => x.title), ['Чужой']);
  assert.throws(() => tenders.get(install(5), other.id), (e) => e.status === 404);

  // Год без событий — убирается; с выбранным мастером хранится три года.
  const form = new URLSearchParams(offer());
  await tenders.bid(other.id, form, '1.2.3.4');
  tenders.choose(install(6), other.id, tenders.get(install(6), other.id).bids[0].id);
  const later = (days) => Date.now() + days * 86_400_000;
  assert.equal(tenders.cleanup(later(300)), 0);
  assert.equal(tenders.cleanup(later(400)), 20);
  assert.deepEqual(fs.readdirSync(dir), [`${other.id}.json`]);
  assert.equal(tenders.list(install(5)).tenders.length, 0);
  assert.equal(tenders.cleanup(later(3 * 365 + 5)), 1);
  fs.rmSync(config.dataDir, { recursive: true, force: true });
});

test('план и фото: приложение кладёт картинку, мастер видит её на странице; запрос закрыли — картинки нет', async (t) => {
  const { server, create, view } = await start(t);
  const id = await create();
  const block = (marker, body) => { const head = Buffer.from([0xff, marker, 0, 0]); head.writeUInt16BE(body.length + 2, 2); return Buffer.concat([head, body]); };
  const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8]), block(0xc0, Buffer.from([8, 4, 0, 4, 0, 1, 1, 0x11, 0])), block(0xda, Buffer.from([1, 1, 0, 0, 63, 0])), Buffer.alloc(400, 0x5a), Buffer.from([0xff, 0xd9])]);
  const put = (n, body, who = OWNER) => fetch(`${server.base}/v1/tenders/${id}/pictures/${n}`, { method: 'PUT', headers: { 'X-Install-ID': who, 'Content-Type': 'image/jpeg' }, body });
  const made = await put(1, jpeg);
  assert.equal(made.status, 200, await made.clone().text());
  assert.equal((await made.json()).pictures, 1);
  assert.equal((await view(id)).pictures, 1);
  assert.equal((await put(2, jpeg, '00000000-0000-4000-8000-000000009999')).status, 404); // чужой запрос
  assert.equal((await put(2, Buffer.alloc(1_600_000, 1))).status, 413);
  const shown = await fetch(`${server.base}/t/${id}/p/1`);
  assert.equal(shown.headers.get('content-type'), 'image/jpeg');
  assert.equal(shown.headers.get('x-content-type-options'), 'nosniff');
  assert.deepEqual(Buffer.from(await shown.arrayBuffer()), jpeg);
  assert.match(await (await fetch(`${server.base}/t/${id}`)).text(), new RegExp(`<img src="/t/${id}/p/1"`));
  assert.equal((await fetch(`${server.base}/t/${id}/p/2`)).status, 404);
  await server.api(OWNER, 'POST', `/v1/tenders/${id}/close`, {});
  assert.equal((await fetch(`${server.base}/t/${id}/p/1`)).status, 410);
});
