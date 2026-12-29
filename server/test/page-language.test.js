// Страницы для мастера и клиента: язык хозяина ссылки, выбор внизу страницы, четыре полных словаря.
import test from 'node:test';
import assert from 'node:assert/strict';
import { startServer, install } from './with-server.js';
import { TEXTS, tradeTitle, TRADE_KEYS, unitIn } from '../src/tender-texts.js';
import { priceOf } from '../src/tender-pages.js';
import { browserLanguage, count, languageOf, money } from '../src/page-kit.js';

const PHONE = { ...process.env, SMS_PROVIDER: 'log' };
const env = { ATTEST_MODE: 'off', PUBLIC_URL: 'https://app.example' };
const OWNER = install(640);
const lines = [{ name: 'Tile the bathroom', unit: 'м²', quantity: 12.5 }, { name: 'Lay skirting', unit: 'пог. м', quantity: 20 }];
/** Русские слова на странице; выбор языка внизу («Русский») не в счёт. */
const cyrillic = (html) => html.replace(/<style>[\s\S]*?<\/style>|<nav class="langs"[\s\S]*?<\/nav>/g, '').match(/[а-яё]+/gi) || [];
const create = (server, lang) => server.api(OWNER, 'POST', '/v1/tenders', { title: 'Bathroom', city: 'Sochi', about: 'Second floor', lines }, lang ? { 'X-App-Language': lang } : {}).then((r) => r.body.id);
async function open(server, address, { method = 'GET', fields, cookie, accept = 'ru-RU' } = {}) {
  const r = await fetch(server.base + address, { method: fields ? 'POST' : method, redirect: 'manual', headers: { 'Accept-Language': accept, ...(cookie ? { Cookie: cookie } : {}) }, body: fields && new URLSearchParams(fields) });
  return { status: r.status, text: await r.text(), cookie: (r.headers.get('set-cookie') || '').split(';')[0], lang: null };
}
const langOf = (page) => /<html lang="([\w-]+)"/.exec(page.text)?.[1];

test('словари полные: одни и те же слова и подстановки на четырёх языках, без русских букв в чужих', () => {
  const shape = (value) => (typeof value === 'string' ? (value.match(/%s/g) || []).length : Object.fromEntries(Object.entries(value).map(([k, v]) => [k, shape(v)])));
  const plain = ({ ...texts }) => { for (const k of ['works', 'missing', 'checks', 'objects', 'worksDays']) delete texts[k]; return shape(texts); };
  for (const lang of ['en', 'es', 'zh']) {
    assert.deepEqual(plain(TEXTS[lang]), plain(TEXTS.ru), lang);
    assert.deepEqual(JSON.stringify(TEXTS[lang]).match(/[а-яё]+/gi), null, lang);
    for (const k of TRADE_KEYS) assert.ok(tradeTitle(k, lang) && !/[а-яё]/i.test(tradeTitle(k, lang)), `${lang} ${k}`);
    for (const n of [0, 1, 2, 5, 21]) for (const k of ['works', 'missing', 'checks', 'objects', 'worksDays']) assert.match(count(lang, n, TEXTS[lang][k]), new RegExp(String(n)), `${lang} ${k} ${n}`);
  }
  assert.deepEqual([1, 3, 5, 21].map((n) => count('ru', n, TEXTS.ru.works)), ['1 работа', '3 работы', '5 работ', '21 работа']);
  assert.deepEqual(['zh-Hans', 'EN', 'ru-RU', 'de', '', undefined].map(languageOf), ['zh', 'en', 'ru', 'en', null, null]);
  assert.deepEqual(['de-DE,de;q=0.9,es;q=0.5', 'fr', '', 'uk,ru;q=0.8'].map((h) => browserLanguage({ headers: { 'accept-language': h } })), ['es', 'en', 'ru', 'ru']);
  assert.equal(unitIn('en', 'м²'), 'm²'); assert.equal(unitIn('es', 'шт.'), 'uds.'); assert.equal(unitIn('zh', 'пог. м'), '延米'); assert.equal(unitIn('ru', 'шт.'), 'шт.'); assert.equal(unitIn('en', 'bag'), 'bag');
  assert.match(money('en', 1200), /₽1,200/);
});

test('цена по‑английски: «1,200.50» и «₽1,200» — те же числа', () => {
  for (const [text, value] of Object.entries({ '1,200.50': 1200.5, '1.200,50': 1200.5, '1,234,567.8': 1234567.8, '₽1,200': 1200, '1200 rub': 1200, '12.5': 12.5, '1 200,5 ₽': 1200.5, '1200 руб.': 1200 })) assert.equal(priceOf(text), value, text);
  for (const text of ['1,2.3,4', '1.2.3', '1,200.50.1']) assert.ok(Number.isNaN(priceOf(text)), text);
});

for (const lang of ['en', 'es', 'zh']) {
  test(`запрос цен на языке хозяина: ${lang} — форма, ошибка, отправлено, своё предложение, закрыто`, async (t) => {
    const server = await startServer(t, { env });
    const id = await create(server, lang === 'zh' ? 'zh-Hans' : lang);
    const code = lang === 'zh' ? 'zh-Hans' : lang;
    const form = await open(server, `/t/${id}`);
    assert.equal(langOf(form), code);
    assert.deepEqual(cyrillic(form.text), []);
    assert.match(form.text, new RegExp(TEXTS[lang].phoneHint.replace('+', '\\+')));

    const wrong = await open(server, `/t/${id}`, { fields: { name: 'John', phone: '415 555', p0: '10', p1: '2' } });
    assert.equal(wrong.status, 400);
    assert.match(wrong.text, new RegExp(TEXTS[lang].errors.phone.replace('+', '\\+')));
    assert.deepEqual(cyrillic(wrong.text), []);

    const sent = await open(server, `/t/${id}`, { fields: { name: 'John', phone: '+1 415 555 2671', p0: '10', p1: '2', days: '14', listed: '1' } });
    assert.equal(sent.status, 200);
    assert.deepEqual(cyrillic(sent.text), []);
    assert.match(sent.text, new RegExp(TEXTS[lang].applied));
    const cookie = sent.cookie;
    const mine = await open(server, `/t/${id}`, { cookie });
    assert.match(mine.text, new RegExp(TEXTS[lang].canChange));
    assert.deepEqual(cyrillic(mine.text), []);

    const { bids } = (await server.api(OWNER, 'GET', `/v1/tenders/${id}`)).body;
    await server.api(OWNER, 'POST', `/v1/tenders/${id}/choose`, { bidId: bids[0].id });
    const chosen = await open(server, `/t/${id}`);
    assert.match(chosen.text, new RegExp(TEXTS[lang].chosen));
    assert.deepEqual(cyrillic(chosen.text), []);
    await server.api(OWNER, 'DELETE', `/v1/tenders/${id}`);
    const gone = await open(server, `/t/${id}`);
    assert.equal(gone.status, 410);
    assert.equal(langOf(gone), code);
    assert.deepEqual(cyrillic(gone.text), []);
  });
}

test('мастер сам выбрал язык — остаётся и дальше; ссылка прежней версии — русская', async (t) => {
  const server = await startServer(t, { env });
  const english = await create(server, 'en');
  const picked = await open(server, `/t/${english}?lang=es`);
  assert.equal(langOf(picked), 'es');
  assert.equal(picked.cookie, 'lang=es');
  assert.equal(langOf(await open(server, `/t/${english}`, { cookie: 'lang=es' })), 'es');
  assert.equal(langOf(await open(server, `/t/${english}?lang=xx`)), 'en');
  const old = await create(server, null);
  assert.equal(langOf(await open(server, `/t/${old}`, { accept: 'en-US' })), 'ru');
  // Адреса, которых нет, и рейтинг — на языке телефона.
  const none = await open(server, '/t/AAAAAAAAAAAA', { accept: 'en-US' });
  assert.equal(none.status, 404);
  assert.deepEqual(cyrillic(none.text), []);
  assert.deepEqual(cyrillic((await open(server, '/c/AAAAAAAAAAAA', { accept: 'es' })).text), []);
});

test('код из SMS и рейтинг мастера — на языке страницы', async (t) => {
  const server = await startServer(t, { env: { ...env, SMS_PROVIDER: PHONE.SMS_PROVIDER, TENDER_REVIEW_DAYS: '0' } });
  const id = await create(server, 'en');
  const sent = await open(server, `/t/${id}`, { fields: { name: 'John', phone: '+1 415 555 2671', p0: '10', p1: '2', listed: '1' } });
  assert.deepEqual(cyrillic(sent.text), []);
  const request = /name="request" value="([^"]+)"/.exec(sent.text)[1], action = /action="(\/verify[^"]*)"/.exec(sent.text)[1];
  const bad = await open(server, action, { fields: { request, code: '000000' } });
  assert.match(bad.text, /Wrong code|valid/);
  assert.deepEqual(cyrillic(bad.text), []);
  const code = /код для \+14155552671: (\d{6})/.exec(server.log)[1];
  const done = await open(server, action, { fields: { request, code } });
  assert.equal(done.status, 200);
  assert.deepEqual(cyrillic(done.text), []);
  const [bid] = (await server.api(OWNER, 'GET', `/v1/tenders/${id}`)).body.bids;
  const rating = await open(server, /href="(\/c\/[^"]+)"/.exec(done.text)[1]);
  assert.equal(rating.status, 200);
  assert.deepEqual(cyrillic(rating.text), []);
  assert.match(bid.contractorUrl, /\/c\//);
});

test('ссылка на объект — на языке хозяина, разделы переведены, картинка для мессенджера — полным адресом', async (t) => {
  const server = await startServer(t, { env });
  const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8]), Buffer.alloc(200, 1)]).toString('base64');
  const body = { title: 'Lake house', text: 'LAKE HOUSE\n12 Shore Road\n\nКОМНАТЫ\nKitchen 12 m²\n\nПЛАТЕЖИ ПО ДОГОВОРУ\n• Deposit: 100\n\nПодготовил: John\nhttps://example.com/x', images: [jpeg] };
  const { id } = (await server.api(OWNER, 'POST', '/v1/share', body, { 'X-App-Language': 'en' })).body;
  const page = await open(server, `/s/${id}`);
  assert.equal(langOf(page), 'en');
  assert.deepEqual(cyrillic(page.text), []);
  assert.match(page.text, /<h2>Rooms<\/h2>/);
  assert.match(page.text, /Prepared by: John/);
  assert.equal(page.text.match(/lake house/gi).length, 3); // вкладка, сообщение и шапка — в тексте второй раз не нужно
  assert.match(page.text, new RegExp(`og:image" content="https://app\\.example/s/${id}/0\\.jpg"`));
  const old = (await server.api(OWNER, 'POST', '/v1/share', { ...body, text: 'КОМНАТЫ\nКухня' })).body.id;
  const russian = (await open(server, `/s/${old}`, { accept: 'en' })).text;
  assert.match(russian, /<h2>Комнаты<\/h2>/);
  assert.match(russian, /Подготовлено \d+ [а-я]+ \d{4} в приложении СтройПлан 3D\. Ссылка открывается до \d+ [а-я]+\./);
  // Разделы ссылок объекта (ObjectLinks.Kind) — тоже заголовки; незнакомый — как прислан; строки — не заголовки.
  const linked = { ...body, text: 'LAKE HOUSE\n\nСМЕТЫ\nHouse — 987\n\n3D‑МОДЕЛИ ПРЕДМЕТОВ И УЧАСТКА\nIKEA\nSofa\n\nNEW 3D SECTION\nLine\n\n房间\n厨房' };
  const links = (await open(server, `/s/${(await server.api(OWNER, 'POST', '/v1/share', linked, { 'X-App-Language': 'en' })).body.id}`)).text;
  assert.deepEqual([...links.matchAll(/<h2>(.*?)<\/h2>/g)].map((m) => m[1]), ['Estimates', '3D models of objects and yard', 'NEW 3D SECTION']);
});
