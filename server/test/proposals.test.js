// Предложение заказчику ссылкой: страница с ценой и вариантами, отметки «смотрит», подпись пальцем, копия PDF, новости мастеру.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { install, startServer } from './with-server.js';
import * as sample from './glb-sample.mjs';

const PNG = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(400, 7)]).toString('base64');
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(400, 1)]).toString('base64');
const PDF = Buffer.concat([Buffer.from('%PDF-1.7\n'), Buffer.alloc(400, 32)]);
const offer = (more = {}) => ({
  number: 'КП-2026-0014', title: 'Ремонт гостиной', client: 'Анна', city: 'Казань', term: '6 недель', start: '12 января', until: '2099-01-10', picture: JPEG,
  maker: { name: 'ИП Иванов', phone: '+7 900 123-45-67' }, best: 1, terms: ['Гарантия 2 года'], notes: ['Мебель не входит'],
  options: [
    { title: 'Просто', total: 420000, sections: [{ title: 'Работа', sum: 300000 }, { title: 'Материалы', sum: 120000 }], pays: [{ title: 'Аванс', sum: 126000, note: '30 %' }] },
    { title: 'Хорошо', note: 'материалы среднего класса', total: 690000, sections: [{ title: 'Работа', sum: 412000 }, { title: 'Материалы', sum: 278000 }], pays: [] },
  ], ...more,
});

test('предложение: страница, варианты, взгляд, подпись, копия и новости', async (t) => {
  const server = await startServer(t), url = server.base;
  const api = async (address, { method = 'GET', body, raw, install: id } = {}) => server.api(id, method, address, raw ?? body);
  const me = install(1), other = install(2);
  const since = new Date(Date.now() - 1000).toISOString();
  const made = (await api('/v1/share/proposal', { method: 'POST', body: offer(), install: me })).body;
  assert.match(made.id, /^[A-Za-z0-9_-]{12}$/);
  assert.ok(made.key, 'по метке ссылку закроют раньше срока');
  assert.equal(made.days, 60);

  const answer = await fetch(`${url}/p/${made.id}`, { headers: { 'accept-language': 'ru' } });
  const body = await answer.text();
  assert.equal(answer.status, 200);
  assert.match(answer.headers.get('content-security-policy'), /script-src 'nonce-/);
  for (const words of ['Ремонт гостиной', 'КП-2026-0014', '690\u00a0000', 'Просто', 'Хорошо', 'Гарантия 2 года', 'tel:+79001234567', 'Согласен — подписать', 'room.jpg']) assert.ok(body.includes(words), words);
  assert.match(body, /const own = location\.hash === '#own'[\s\S]*\$\('open'\)\.disabled = true/, 'мастер за заказчика не подпишет');
  assert.ok(!/ style="/.test(body), 'стили в атрибутах политика страницы не пустит');
  assert.equal((await fetch(`${url}/p/${made.id}/room.jpg`)).status, 200);
  assert.equal((await fetch(`${url}/p/${made.id}/sign.png`)).status, 404, 'подписи ещё нет');
  assert.match(await (await fetch(`${url}/p/${made.id}?lang=en`)).text(), /I agree — sign/);

  // Чужой об этом предложении ничего не узнаёт.
  assert.equal((await api(`/v1/share/proposal/${made.id}`, { install: other })).status, 404);
  const look = (seconds, choice) => fetch(`${url}/p/${made.id}/look`, { method: 'POST', body: JSON.stringify({ seconds, choice }) });
  await fetch(`${url}/p/${made.id}/open`, { method: 'POST' });
  await look({ price: 40, model: 10 }, 0);
  await look({ price: 500, terms: 5, чужое: 9 });
  let state = (await api(`/v1/share/proposal/${made.id}`, { install: me })).body;
  assert.equal(state.opens, 1);
  assert.equal(state.place, 'price');
  assert.equal(state.choice, 0);
  assert.equal(state.seconds, 110, 'за один раз — не больше минуты');
  assert.equal(state.signed, null);

  const sign = (more) => fetch(`${url}/p/${made.id}/sign`, { method: 'POST', body: JSON.stringify({ name: 'Анна Петрова', option: 1, image: `data:image/png;base64,${PNG}`, ...more }) });
  assert.equal((await sign({ name: ' ' })).status, 400);
  assert.equal((await sign({ option: 7 })).status, 400);
  assert.equal((await sign({ image: 'data:image/png;base64,AAAA' })).status, 400);
  assert.equal((await api(`/v1/share/proposal/${made.id}/copy`, { method: 'PUT', raw: PDF, install: me })).status, 409, 'копия — только после подписи');
  assert.equal((await sign()).status, 200);
  const again = await (await sign({ name: 'Другой Человек', option: 0 })).json();
  assert.equal(again.name, 'Анна Петрова', 'второй раз не подписывают');
  state = (await api(`/v1/share/proposal/${made.id}`, { install: me })).body;
  assert.deepEqual([state.signed.name, state.signed.option, state.signed.total], ['Анна Петрова', 1, 690000]);
  assert.equal(state.signed.image, PNG);
  assert.match(await (await fetch(`${url}/p/${made.id}`)).text(), /Подписано/);

  assert.equal((await api(`/v1/share/proposal/${made.id}/copy`, { method: 'PUT', raw: PDF, install: other })).status, 404);
  assert.equal((await api(`/v1/share/proposal/${made.id}/copy`, { method: 'PUT', raw: Buffer.alloc(500), install: me })).status, 400);
  assert.equal((await api(`/v1/share/proposal/${made.id}/copy`, { method: 'PUT', raw: PDF, install: me })).status, 200);
  const copy = await fetch(`${url}/p/${made.id}/copy.pdf`);
  assert.equal(copy.headers.get('content-type'), 'application/pdf');
  assert.match(await (await fetch(`${url}/p/${made.id}`)).text(), /copy\.pdf/);

  const { items } = (await api(`/v1/news?since=${encodeURIComponent(since)}`, { install: me })).body;
  assert.deepEqual(items.filter((x) => x.kind === 'proposal').map((x) => x.status), ['opened', 'signed']);
  assert.equal(items.find((x) => x.status === 'opened').place, 'price');
  const list = (await api('/v1/share/proposals', { install: me })).body;
  assert.equal(list.proposals.length, 1);
  assert.equal(list.proposals[0].signed.image, undefined, 'в списке — без рисунка');
  assert.ok(list.proposals[0].url.endsWith(`/p/${list.proposals[0].id}`), 'второй телефон аккаунта откроет страницу');
  assert.equal(list.proposals[0].title, 'Ремонт гостиной');

  const seen = (await api('/v1/share/links', { install: me })).body;
  const mine = seen.links.find((x) => x.kind === 'proposal');
  assert.equal(mine.to, 'Анна');
  await api('/v1/share/links/close', { method: 'POST', body: { key: made.key }, install: me });
  assert.equal((await fetch(`${url}/p/${made.id}`)).status, 410);
  assert.equal((await fetch(`${url}/p/${made.id}/copy.pdf`)).status, 404, 'закрыли — содержимого нет');
});

test('срок цены вышел: подписать нельзя, на странице — что делать и телефон', async (t) => {
  const server = await startServer(t), me = install(5);
  const made = (await server.api(me, 'POST', '/v1/share/proposal', offer({ until: '2020-01-10' }))).body;
  const body = await (await fetch(`${server.base}/p/${made.id}`)).text();
  assert.ok(body.includes('Попросите исполнителя обновить предложение') && body.includes('tel:+79001234567') && !body.includes('id="form"'));
  const answer = await fetch(`${server.base}/p/${made.id}/sign`, { method: 'POST', body: JSON.stringify({ name: 'Анна Петрова', option: 1, image: `data:image/png;base64,${PNG}` }) });
  assert.equal(answer.status, 409);
  assert.equal((await answer.json()).code, 'old');
  assert.equal((await server.api(me, 'GET', `/v1/share/proposal/${made.id}`)).body.signed, null);
});

test('без цены не отправить; своя 3D‑модель встаёт на страницу, чужая — нет', async (t) => {
  const server = await startServer(t), url = server.base;
  const api = async (address, { method = 'GET', body, raw, install: id } = {}) => server.api(id, method, address, raw ?? body);
  const me = install(3), other = install(4);
  assert.equal((await api('/v1/share/proposal', { method: 'POST', body: offer({ options: [] }), install: me })).status, 400);
  const model = (await api('/v1/share/model?title=Комната&kind=room', { method: 'PUT', raw: Buffer.concat([Buffer.from('PK'), Buffer.alloc(300)]), install: me })).body;
  await api(`/v1/share/model/${model.id}/glb`, { method: 'PUT', raw: sample.room(), install: me });
  const own = (await api('/v1/share/proposal', { method: 'POST', body: offer({ model: model.id }), install: me })).body;
  const page = await (await fetch(`${url}/p/${own.id}`)).text();
  assert.ok(page.includes(`/m/${model.id}.glb`) && page.includes('id="stage"') && page.includes('data-place="model"'), 'комнату можно крутить прямо в предложении');
  const theirs = (await api('/v1/share/proposal', { method: 'POST', body: offer({ model: model.id }), install: other })).body;
  assert.ok(!(await (await fetch(`${url}/p/${theirs.id}`)).text()).includes(model.id), 'чужую модель не приложить');
});

test('чужие предложения с диска не читаем; лишнее место — давние без подписи; у одной установки — свой предел', async (t) => {
  const { config } = await import('../src/config.js');
  config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'proposals-'));
  const proposals = await import('../src/proposals.js');
  t.after(() => { for (const name of ['PROPOSAL_CAP_MB', 'PROPOSAL_OWNER_MB']) delete process.env[name]; fs.rmSync(config.dataDir, { recursive: true, force: true }); });
  const make = (n) => proposals.create(install(n), offer()).id;
  const mine = make(1), theirs = Array.from({ length: 12 }, (_, i) => make(2 + i));
  proposals.news(install(1), 0);
  const read = t.mock.method(fs, 'readFileSync');
  proposals.news(install(1), 0);
  assert.equal(proposals.all(install(1)).proposals.length, 1);
  assert.equal(read.mock.callCount(), 2);
  read.mock.restore();
  assert.equal(proposals.sign(mine, { name: 'Анна Петрова', option: 0, image: PNG }, '1.1.1.1').ok, true);
  process.env.PROPOSAL_CAP_MB = '0.004';
  proposals.enforceCap();
  assert.ok(proposals.links.alive(mine), 'подписанное остаётся');
  const left = theirs.filter((id) => proposals.links.alive(id)).length;
  assert.ok(left >= 1 && left < 12, String(left));
  process.env.PROPOSAL_OWNER_MB = '0.001';
  assert.throws(() => make(1), (e) => e.status === 429 && /«Кто видит объект»/.test(e.message));
});
