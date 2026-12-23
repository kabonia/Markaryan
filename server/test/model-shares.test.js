import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import vm from 'node:vm';
import zlib from 'node:zlib';
import { Readable } from 'node:stream';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import * as sample from './glb-sample.mjs';
import { measure } from '../src/model-page/glb.js';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'models-'));
process.env.PUBLIC_URL = 'https://plan.example';
const shares = await import('../src/model-shares.js');

/** Запрос, как от приложения: тело — байты модели. */
function request(bytes) {
  const req = Readable.from([bytes]);
  req.headers = { 'content-length': String(bytes.length) };
  return req;
}
const usdz = Buffer.concat([Buffer.from('PK\x03\x04'), Buffer.alloc(4000, 7)]);
/** JPEG 1200 × 900: заголовок, как у снимка приложения. */
const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10]), Buffer.alloc(14, 1), Buffer.from([0xff, 0xc0, 0x00, 0x11, 0x08, 0x03, 0x84, 0x04, 0xb0]), Buffer.alloc(500, 1)]);
const glb = sample.room();
const pageData = (page) => JSON.parse(/id="data"[^>]*>(.*?)<\/script>/s.exec(page)[1]);


test('ссылка на 3D‑модель: модель, снимок, страница с AR Quick Look', async () => {
  shares.reset();
  const made = await shares.create('install-models-0001', request(usdz), 'Куча песка <b>');
  assert.match(made.url, /\/m\/[A-Za-z0-9_-]{12}$/);
  assert.equal(shares.poster(made.id, jpeg, 'install-models-0001').ok, true);
  // Чужая установка снимок не подменит.
  assert.throws(() => shares.poster(made.id, jpeg, 'install-someone-else'), /не найдена/);
  const page = shares.page(made.id);
  assert.match(page, /rel="ar"/);
  assert.match(page, /Куча песка &lt;b&gt;/);
  assert.equal(shares.file(made.id, 'usdz').size, usdz.length);
  assert.equal(shares.file(made.id, 'usdz').type, 'model/vnd.usdz+zip');
  assert.equal(shares.page('nope'), null);
});

test('не модель и не JPEG — отказ; лимит 10 ссылок в сутки', async () => {
  shares.reset();
  await assert.rejects(shares.create('install-models-0002', request(Buffer.alloc(500, 1)), 'x'), /не модель/);
  const made = await shares.create('install-models-0002', request(usdz), 'x');
  assert.throws(() => shares.poster(made.id, Buffer.alloc(500, 1), 'install-models-0002'), /JPEG/);
  for (let i = 0; i < 9; i++) await shares.create('install-models-0002', request(usdz), 'x');
  await assert.rejects(shares.create('install-models-0002', request(usdz), 'x'), /10 ссылок/);
});

test('ответ потерялся — повтор той же отправки ведёт к той же ссылке, лимит не тратится', async () => {
  shares.reset();
  const me = 'install-models-0021', draft = 'A1B2C3D4-0000-4000-8000-000000000001';
  const first = await shares.create(me, request(usdz), 'x', { draft });
  const again = await shares.create(me, request(usdz), 'x', { draft });
  assert.equal(again.id, first.id);
  assert.ok(Date.parse(first.until) > Date.now() + 29 * 86_400_000);
  assert.notEqual((await shares.create('install-models-0022', request(usdz), 'x', { draft })).id, first.id);
  for (let i = 0; i < 9; i++) await shares.create(me, request(usdz), 'x');
  await assert.rejects(shares.create(me, request(usdz), 'x'), /10 ссылок/);
  assert.equal((await shares.create(me, request(usdz), 'x', { draft })).id, first.id);
  // Закрытую ссылку повтор не оживляет.
  shares.links.close(first.id);
  shares.reset();
  assert.notEqual((await shares.create(me, request(usdz), 'x', { draft })).id, first.id);
});

test('GLB и снимок рядом с USDZ: модель вертится в браузере, размеры — от стены до стены', async () => {
  shares.reset();
  const me = 'install-models-0003';
  const made = await shares.create(me, request(usdz), 'Гостиная', { lang: 'ru', kind: 'room', size: '4.2x3.4x2.7' });
  assert.deepEqual(made.accepts, ['glb', 'poster']);
  assert.deepEqual(await shares.glb(made.id, request(glb), me), { ok: true });
  shares.poster(made.id, jpeg, me);
  const { body, headers } = shares.open(made.id, 'NONCE');
  assert.equal(shares.file(made.id, 'glb').size, glb.length);
  assert.equal(shares.file(made.id, 'glb').type, 'model/gltf-binary');
  // Полный адрес картинки и её размер — иначе мессенджер её не покажет.
  assert.match(body, new RegExp(`og:image" content="https://plan\\.example/m/${made.id}\\.jpg"`));
  assert.match(body, /og:image:width" content="1200"><meta property="og:image:height" content="900"/);
  for (const value of ['4,20', '3,40', '2,70', 'потолок, м', 'от стены до стены', 'Поставить в комнате', 'Скачать']) assert.ok(body.includes(value), value);
  const data = pageData(body);
  assert.equal(data.glb.bytes, glb.length);
  assert.deepEqual([data.box.cut, data.box.inside, data.lid], [true, true, null]);
  assert.deepEqual([data.box.values[0], data.box.values[2]], ['4,20 м', '3,40 м']);
  // Своё — только своё: ни одного чужого адреса, скрипты — по метке этого ответа.
  assert.match(headers['Content-Security-Policy'], /default-src 'none'; script-src 'nonce-NONCE'/);
  assert.equal([...body.matchAll(/<script(?![^>]*nonce="NONCE")/g)].length, 0);
  assert.deepEqual([...body.matchAll(/(?:src|href)="(https?:[^"]+)"/g)].map((m) => m[1]), []);
  assert.doesNotMatch(body, / style="/);
});

test('GLB: чужой, битый и со ссылками наружу — отказ, прежний файл остаётся', async () => {
  shares.reset();
  const me = 'install-models-0004';
  const made = await shares.create(me, request(usdz), 'x');
  await shares.glb(made.id, request(glb), me);
  await assert.rejects(shares.glb(made.id, request(glb), 'install-someone-else'), /не найдена/);
  await assert.rejects(shares.glb('AAAAAAAAAAAA', request(glb), me), /не найдена/);
  const outside = new sample.Sample().box('floor', 0, [0, 0, 0], [1, 1, 1]);
  outside.json.images = [{ uri: 'https://other.example/a.png' }];
  outside.json.textures = [{ source: 0 }]; outside.json.samplers = [{}];
  for (const bad of [Buffer.alloc(500, 1), glb.subarray(0, glb.length - 40), usdz, outside.bytes()]) await assert.rejects(shares.glb(made.id, request(bad), me), /не модель GLB/);
  assert.equal(shares.file(made.id, 'glb').size, glb.length);
  await shares.squeeze(made.id);
  assert.deepEqual(fs.readdirSync(path.join(config.dataDir, 'models', made.id)).sort(), ['meta.json', 'model.glb', 'model.glb.gz', 'model.usdz']);
  // Слишком большой виден по заголовку — ничего не пишем.
  const huge = request(glb); huge.headers['content-length'] = String(shares.MAX_MODEL + 1);
  await assert.rejects(shares.glb(made.id, huge, me), (e) => e.status === 413);
});

test('GLB: чужое описание не занимает сервер — ни повторами частей, ни длинными именами, ни строками вместо чисел', () => {
  const box = { min: [0, 0, 0], max: [1, 1, 1], count: 36 };
  const many = (count, make) => Array.from({ length: count }, (_, i) => make(i));
  const quick = (gltf) => { const from = performance.now(); const size = measure(gltf); assert.ok(performance.now() - from < 20_000, 'размеры считались слишком долго'); return size; };
  // Одна сетка из 40 тысяч частей на 50 тысячах узлов — два миллиарда частей при файле в мегабайт.
  assert.equal(quick({ nodes: many(50_000, () => ({ mesh: 0 })), meshes: [{ primitives: many(40_000, () => ({ attributes: { POSITION: 0 } })) }], accessors: [box] }), null);
  // Узел‑веер: каждый родитель перечисляет одних и тех же детей.
  assert.equal(quick({ nodes: many(3000, () => ({ children: many(3000, (i) => i) })), meshes: [{}], scenes: [{ nodes: [0] }], accessors: [box] }), null);
  // Имя и числа строками в миллион знаков на каждом из многих проходов.
  const long = 'roof ' + 'x'.repeat(1_000_000), digits = '1'.repeat(1_000_000);
  const same = { name: long, mesh: 0, matrix: many(16, () => digits), translation: [digits, digits, digits] };
  assert.deepEqual(quick({ nodes: [{ children: many(50_000, () => 1) }, same], scenes: [{ nodes: [0] }], meshes: [{ name: long, primitives: [{ attributes: { POSITION: 0 }, indices: 0 }] }], accessors: [box] })?.max, [1, 1, 1]);
  // Обычная модель считается как прежде.
  assert.deepEqual(measure({ nodes: [{ mesh: 0, translation: [2, 0, 0] }], meshes: [{ primitives: [{ attributes: { POSITION: 0 } }] }], accessors: [box] }).min, [2, 0, 0]);
});

test('сжатая копия — браузеру, который умеет; тот же файл второй раз не качается', async () => {
  shares.reset();
  const me = 'install-models-0005';
  const made = await shares.create(me, request(usdz), 'x');
  await shares.glb(made.id, request(glb), me);
  await shares.squeeze(made.id);
  const found = shares.file(made.id, 'glb');
  const packed = shares.answer(found, { 'accept-encoding': 'gzip, br' });
  assert.equal(packed.headers['Content-Encoding'], 'gzip');
  assert.ok(packed.headers['Content-Length'] < glb.length);
  assert.deepEqual(zlib.gunzipSync(fs.readFileSync(packed.path)), glb);
  assert.equal(shares.answer(found, {}).plain, true);
  assert.equal(shares.answer(found, { 'accept-encoding': 'gzip', range: 'bytes=0-9' }).plain, true);
  assert.equal(shares.answer(found, { 'if-none-match': `W/${found.tag}` }).status, 304);
  // Закрыли — содержимого нет, досылать некуда.
  shares.links.close(made.id);
  assert.equal(shares.file(made.id, 'glb'), null);
  assert.equal(shares.open(made.id), null);
  await assert.rejects(shares.glb(made.id, request(glb), me), /не найдена/);
  assert.deepEqual(fs.readdirSync(path.join(config.dataDir, 'models', made.id)), ['meta.json']);
});

test('дом: крыша снимается, земля участка и свесы в размеры не входят; предмет — длина, ширина, высота', async () => {
  shares.reset();
  const me = 'install-models-0006';
  const house = await shares.create(me, request(usdz), 'Дом', { lang: 'en', kind: 'house' });
  await shares.glb(house.id, request(sample.house()), me);
  const page = shares.page(house.id);
  assert.equal(pageData(page).lid, 'roof');
  for (const value of ['10.20', '8.20', '6.12', 'height, m', 'No roof', 'Place it in front of you']) assert.ok(page.includes(value), value);
  const item = await shares.create(me, request(usdz), '', { lang: 'zh-Hans', kind: 'item' });
  await shares.glb(item.id, request(sample.item()), me);
  const zh = shares.page(item.id);
  assert.match(zh, /lang="zh-Hans"/);
  assert.match(zh, /0\.62/);
  assert.match(zh, /\.usdz#allowsContentScaling=0/);
  assert.match(zh, /<h1>3D 模型<\/h1>/);
  assert.match(shares.page((await shares.create(me, request(usdz), 'Casa', { lang: 'es' })).id), /Descargar/);
});

test('ссылка прежнего приложения: только USDZ, без языка и частей — страница честная', async () => {
  const id = 'OLDmodel0001', folder = path.join(config.dataDir, 'models', id);
  fs.mkdirSync(folder, { recursive: true });
  fs.writeFileSync(path.join(folder, 'model.usdz'), usdz);
  fs.writeFileSync(path.join(folder, 'meta.json'), JSON.stringify({ title: 'Старая', size: usdz.length, createdAt: new Date().toISOString() }));
  const page = shares.page(id);
  assert.match(page, /lang="ru"/);
  assert.equal(pageData(page).glb, null);
  assert.match(page, /Повернуть эту модель можно на iPhone и iPad/);
  assert.doesNotMatch(page, /og:image/);
  assert.doesNotMatch(page, /id="sizes"/);
});

test('слова страницы одинаковы на всех языках, скрипт страницы разбирается', async () => {
  const { MODEL, WALK } = await import('../src/model-page/texts.js');
  for (const table of [MODEL, WALK]) for (const lang of ['en', 'es', 'zh']) assert.deepEqual(Object.keys(table[lang]).sort(), Object.keys(table.ru).sort(), lang);
  const { SCRIPT } = await import('../src/model-page/page.js');
  const code = shares.script(SCRIPT);
  assert.doesNotThrow(() => new vm.Script(code));
  assert.doesNotMatch(code.replace(/http:\/\/www\.w3\.org\/2000\/svg/g, ''), /https?:\/\//);
  assert.equal(shares.script('/m/viewer-000000000000.js'), null);
});

test('всё вместе по сети: загрузка, страница, файл, просмотрщик, чужому — 404', async (t) => {
  const data = fs.mkdtempSync(path.join(os.tmpdir(), 'models-http-')), PORT = 18457, base = `http://127.0.0.1:${PORT}`;
  const child = spawn(process.execPath, ['src/index.js'], { env: { ...process.env, NODE_ENV: 'test', PORT: String(PORT), DATA_DIR: data, PUBLIC_URL: base, APP_TOKEN: '' }, stdio: 'pipe' });
  t.after(async () => { child.kill(); await once(child, 'exit').catch(() => {}); fs.rmSync(data, { recursive: true, force: true }); });
  for (let i = 0; i < 100; i++) { if (await fetch(`${base}/health`).then((r) => r.ok, () => false)) break; await new Promise((r) => setTimeout(r, 100)); }
  const headers = { 'x-install-id': 'install-models-http-1', 'x-app-language': 'es' };
  const put = (address, body, more = {}) => fetch(base + address, { method: 'PUT', headers: { ...headers, ...more }, body });
  const made = await (await put(`/v1/share/model?${new URLSearchParams({ title: 'Salón', kind: 'room', size: '4.2x3.4x2.7' })}`, usdz)).json();
  assert.deepEqual(made.accepts, ['glb', 'poster']);
  assert.equal((await put(`/v1/share/model/${made.id}/glb`, glb)).status, 200);
  assert.equal((await put(`/v1/share/model/${made.id}/glb`, glb, { 'x-install-id': 'install-models-http-2' })).status, 404);
  assert.equal((await put(`/v1/share/model/${made.id}/poster`, jpeg)).status, 200);
  const page = await fetch(made.url), text = await page.text();
  assert.equal(page.status, 200);
  assert.equal(page.headers.get('x-content-type-options'), 'nosniff');
  assert.match(text, /Colocar en la habitación/);
  const viewer = await fetch(base + /src="(\/m\/viewer-[^"]+)"/.exec(text)[1]);
  assert.match(viewer.headers.get('cache-control'), /immutable/);
  const file = await fetch(`${base}/m/${made.id}.glb`);
  assert.equal(file.headers.get('content-type'), 'model/gltf-binary');
  assert.deepEqual(Buffer.from(await file.arrayBuffer()), glb);
  assert.equal((await fetch(`${base}/m/${made.id}.glb`, { headers: { 'if-none-match': file.headers.get('etag') } })).status, 304);
  assert.equal((await fetch(`${base}/m/${made.id}.glb`, { headers: { range: 'bytes=0-3' } })).status, 206);
  assert.equal((await fetch(`${base}/m/AAAAAAAAAAAA`)).status, 404);
  // Человек передумал отправлять: приложение закрывает ссылку по метке из ответа.
  const shut = await fetch(`${base}/v1/share/links/close`, { method: 'POST', headers: { ...headers, 'content-type': 'application/json' }, body: JSON.stringify({ key: made.key }) });
  assert.deepEqual(await shut.json(), { ok: true, closed: 1 });
  assert.equal((await fetch(`${base}/m/${made.id}.glb`)).status, 404);
});
