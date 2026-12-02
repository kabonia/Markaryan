import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'walks-'));
const walks = await import('../src/walk-shares.js');
const jpeg = (n) => Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(2000 + n, n)]).toString('base64');

test('прогулка для клиента: кадры, страница‑плеер, подписи комнат, без лишнего', () => {
  walks.reset();
  const made = walks.create('install-walks-00001', { title: 'Квартира <b>на Морской</b>', lang: 'ru', frames: [
    { image: jpeg(1), room: 'Гостиная' }, { image: jpeg(2), room: 'Спальня' }, { image: 'не картинка', room: 'x' },
  ] });
  assert.match(made.url, /\/w\/[A-Za-z0-9_-]{12}$/);
  assert.equal(made.days, 60);
  // Не JPEG — не попал; кадры по номерам, чужой номер — нет.
  assert.ok(walks.image(made.id, 0));
  assert.ok(walks.image(made.id, 1));
  assert.equal(walks.image(made.id, 2), null);
  assert.equal(walks.image('../../etc/pas', 0), null);
  const page = walks.page(made.id);
  assert.match(page, /ПРОГУЛКА ПО ДИЗАЙНУ/);
  assert.match(page, /Гостиная/);
  assert.doesNotMatch(page, /<b>на Морской<\/b>/); // название экранируется
  assert.match(page, /\/w\/[A-Za-z0-9_-]{12}\/1\.jpg/);
  // Английское приложение — английская страница.
  const en = walks.create('install-walks-00001', { title: 'Flat', lang: 'en', frames: [{ image: jpeg(3), room: 'Living room' }, { image: jpeg(4), room: 'Bedroom' }] });
  assert.match(walks.page(en.id), /DESIGN WALKTHROUGH/);
  // Меньше двух кадров — ошибка; больше 20 ссылок в сутки — отказ.
  assert.throws(() => walks.create('install-walks-00002', { frames: [{ image: jpeg(5) }] }), (e) => e.status === 400);
  for (let i = 0; i < 18; i++) walks.create('install-walks-00001', { frames: [{ image: jpeg(6) }, { image: jpeg(7) }] });
  assert.throws(() => walks.create('install-walks-00001', { frames: [{ image: jpeg(6) }, { image: jpeg(7) }] }), (e) => e.status === 429);
  walks.enforceCap();
  assert.ok(walks.page(made.id));
});
