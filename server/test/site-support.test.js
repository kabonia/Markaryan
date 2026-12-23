// Обращение с сайта: как ответить человеку, номер аккаунта, пределы, страница менеджера, русский и английский.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { startServer, install } from './with-server.js';

const KEY = 'site-support-admin-key';
const env = { BILLING_ENABLED: '1', SUPPORT_ADMIN_KEY: KEY };
const basic = { Authorization: `Basic ${Buffer.from(`Ольга:${KEY}`).toString('base64')}` };
const page = (server, address, headers = {}) => fetch(server.base + address, { headers }).then(async (r) => ({ status: r.status, text: await r.text() }));
const write = (server, fields, { from = '203.0.113.10', lang = 'ru' } = {}) => fetch(`${server.base}/support?lang=${lang}`, {
  method: 'POST', headers: { 'X-Forwarded-For': from }, body: new URLSearchParams(fields),
}).then(async (r) => ({ status: r.status, text: await r.text() }));
const tickets = (server) => { try { return Object.values(JSON.parse(fs.readFileSync(path.join(server.dir, 'support.json'), 'utf8')).tickets); } catch { return []; } };
/** Ответ или команда менеджера со страницы обращения. */
async function manage(server, number, fields) {
  const { text } = await page(server, `/support/admin/${number}`, basic);
  const token = /name="token" value="([0-9a-f]+)"/.exec(text)[1];
  return fetch(`${server.base}/support/admin/${number}`, { method: 'POST', headers: basic, body: new URLSearchParams({ token, ...fields }) }).then((r) => r.text());
}
const cyrillic = (html) => html.replace(/<style>[\s\S]*?<\/style>|<nav[\s\S]*?<\/nav>/g, '').match(/[а-яё]+/gi) || [];

test('без контакта и номера аккаунта обращение не принимается, текст остаётся в форме', async (t) => {
  const server = await startServer(t, { env });
  const empty = await write(server, { text: 'Кредиты не пришли' });
  assert.equal(empty.status, 400);
  assert.match(empty.text, /почту, телефон или Telegram/);
  assert.match(empty.text, />Кредиты не пришли<\/textarea>/);
  const odd = await write(server, { text: 'Кредиты не пришли', contact: 'иван' });
  assert.equal(odd.status, 400);
  assert.match(odd.text, /name="contact" value="иван"[^>]*aria-invalid="true"/);
  assert.equal(tickets(server).length, 0);

  // На английском — тоже понятно, без русских слов.
  const english = await write(server, { text: 'No credits' }, { lang: 'en' });
  assert.match(english.text, /email, phone or Telegram/i);
  assert.deepEqual(cyrillic(english.text), []);
});

test('почта, телефон и Telegram: у менеджера кнопки с готовым текстом и отметка «ответили»', async (t) => {
  const server = await startServer(t, { env });
  const sent = await write(server, { text: 'Кредиты не пришли', contact: 'ivan@example.ru, @ivan_stroy, 8 (916) 123-45-67' });
  assert.equal(sent.status, 200);
  assert.match(sent.text, /№1001/);
  assert.match(sent.text, /ivan@example\.ru/);
  assert.ok(!tickets(server)[0].installId.includes('203.0.113.10'));

  let html = (await page(server, '/support/admin/1001', basic)).text;
  assert.match(html, /href="mailto:ivan@example\.ru\?subject=[^"]+1001/);
  assert.match(html, /href="tel:\+79161234567"/);
  assert.match(html, /href="https:\/\/t\.me\/ivan_stroy/);

  // Ответ сам до человека не дойдёт: он сохраняется, уходит письмом, и только потом менеджер отмечает «ответили».
  html = await manage(server, 1001, { text: 'Кредиты начислены, проверьте баланс' });
  assert.equal(tickets(server)[0].status, 'open');
  assert.match(decodeURIComponent(/href="mailto:[^"]+"/.exec(html)[0].replaceAll('&amp;', '&')), /Кредиты начислены, проверьте баланс/);
  html = await manage(server, 1001, { done: '1' });
  assert.equal(tickets(server)[0].status, 'answered');
  assert.match(html, /Ольга/);
});

test('номер аккаунта: обращение видно в приложении, неверный — понятная ошибка', async (t) => {
  const server = await startServer(t, { env });
  const mine = install(601);
  const { code } = (await server.api(mine, 'GET', '/v1/billing/me')).body;
  assert.match(code, /^SP-/);

  const wrong = await write(server, { text: 'Не открывается обмер', account: 'SP-0000-0000' });
  assert.equal(wrong.status, 400);
  assert.match(wrong.text, /Такого номера аккаунта нет/);
  assert.equal(tickets(server).length, 0);

  const sent = await write(server, { text: 'Не открывается обмер', account: code.toLowerCase() });
  assert.equal(sent.status, 200);
  assert.match(sent.text, /в приложение/);
  const list = (await server.api(mine, 'GET', '/v1/support/tickets')).body.tickets;
  assert.equal(list[0].messages[0].text, 'Не открывается обмер');
  await manage(server, 1001, { text: 'Обновите приложение' });
  assert.equal((await server.api(mine, 'GET', '/v1/support/tickets')).body.tickets[0].messages.at(-1).text, 'Обновите приложение');

  // Номер мог назвать не хозяин: данные стираются только после ответа из самого приложения.
  assert.match(await manage(server, 1001, { text: '/удалить 1001' }), /из приложения/);
  assert.equal(tickets(server).length, 1);
  await server.api(mine, 'POST', `/v1/support/tickets/${list[0].id}/messages`, { text: 'Да, это я, удалите' });
  assert.match(await manage(server, 1001, { text: '/удалить 1001' }), /данные человека удалены/);
  assert.equal(tickets(server).length, 0);
});

test('кредиты с сайта: без аккаунта — отказ с пояснением, после привязки — начисляются', async (t) => {
  const server = await startServer(t, { env });
  const mine = install(602);
  const before = (await server.api(mine, 'GET', '/v1/billing/me')).body;
  await write(server, { text: 'Списали дважды', contact: '+1 415 555 2671' });
  assert.match(await manage(server, 1001, { text: '/кредиты 7' }), /Начислить некуда/);
  assert.ok(!tickets(server)[0].messages.some((m) => m.credits));
  assert.match(await manage(server, 1001, { text: '/аккаунт SP-0000-0000' }), /нет/);
  await manage(server, 1001, { text: `/аккаунт ${before.code}` });
  await manage(server, 1001, { text: '/кредиты 7' });
  assert.equal((await server.api(mine, 'GET', '/v1/billing/me')).body.credits, before.credits + 7);

  // Удалить обращение без аккаунта — только его, остальные с того же адреса остаются.
  await write(server, { text: 'Первый вопрос', contact: 'a@example.com' });
  await write(server, { text: 'Второй вопрос', contact: 'b@example.com' });
  assert.match(await manage(server, 1002, { text: '/удалить 1002' }), /удалено/);
  assert.deepEqual(tickets(server).map((x) => x.number).sort(), [1001, 1003]);
});

test('пределы: на адрес, на контакт и на аккаунт; обращения из приложения сайт не занимает', async (t) => {
  const server = await startServer(t, { env });
  for (let i = 0; i < 5; i += 1) assert.equal((await write(server, { text: `вопрос ${i}`, contact: `one${i}@example.com` })).status, 200);
  assert.equal((await write(server, { text: 'шестой', contact: 'six@example.com' })).status, 429);
  // Другой адрес, тот же контакт — как бы его ни записали.
  const same = ['+7 916 123-45-67', '89161234567', '8 (916) 123 45 67', '+79161234567'];
  const answers = [];
  for (const [i, contact] of same.entries()) answers.push((await write(server, { text: 'позвоните', contact }, { from: `198.51.100.${i}` })).status);
  assert.deepEqual(answers, [200, 200, 200, 429]);
  const mine = install(603);
  const { code } = (await server.api(mine, 'GET', '/v1/billing/me')).body;
  const bound = [];
  for (let i = 0; i < 4; i += 1) bound.push((await write(server, { text: 'из браузера', account: code }, { from: `198.51.100.${50 + i}` })).status);
  assert.deepEqual(bound, [200, 200, 200, 429]);
  assert.equal((await server.api(mine, 'POST', '/v1/support/tickets', { text: 'из приложения' })).status, 200);
});
