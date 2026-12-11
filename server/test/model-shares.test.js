import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { Readable } from 'node:stream';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'models-'));
const shares = await import('../src/model-shares.js');

/** Запрос, как от приложения: тело — байты модели. */
function request(bytes) {
  const req = Readable.from([bytes]);
  req.headers = { 'content-length': String(bytes.length) };
  return req;
}
const usdz = Buffer.concat([Buffer.from('PK\x03\x04'), Buffer.alloc(4000, 7)]);
const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(500, 1)]);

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
