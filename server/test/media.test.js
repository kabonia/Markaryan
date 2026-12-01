import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'media-'));
const media = await import('../src/media.js');
const ME = '00000000-0000-4000-8000-000000000401', OTHER = '00000000-0000-4000-8000-000000000402';
const jpeg = (n = 2000) => Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(n, 7)]);
const mp4 = () => Buffer.concat([Buffer.from([0, 0, 0, 24]), Buffer.from('ftypisom'), Buffer.alloc(400, 1)]);

/** «Видеокарта» в памяти: принимает кадры и план, «рендерит» и отдаёт файлы. */
function fakeGPU({ fail = false, noStills = false } = {}) {
  const jobs = {};
  return {
    jobs,
    put: async (id, name, file) => { const j = (jobs[id] ??= { files: {} }); j.files[name] = fs.readFileSync(file); },
    run: async (id, command) => { jobs[id].command = command; jobs[id].polls = 0; },
    status: async (id) => {
      const job = jobs[id]; job.polls += 1;
      if (fail) return { stage: 'failed', progress: 0, error: 'нет кадров' };
      return job.polls < 3 ? { stage: 'render', progress: 0.5 } : { stage: 'done', progress: 1 };
    },
    fetch: async (id, name, file) => {
      if (name.endsWith('.mp4')) return fs.writeFileSync(file, mp4());
      if (name.endsWith('.json')) return fs.writeFileSync(file, JSON.stringify({ samples: [] }));
      if (noStills && name.startsWith('stills/')) throw new Error('gpu fetch: 3 not ready');
      return fs.writeFileSync(file, jpeg(500));
    },
    clean: async (id) => { jobs[id].cleaned = true; },
  };
}

test('кино‑прогулка: план и кадры → видеокарта → видео, 4K, трек и кадры 4K; задание на видеокарте убирается', async () => {
  const gpu = fakeGPU();
  media.setTransport(gpu, 2);
  const plan = { scene: 'interior', title: 'Квартира у моря', shots: [{ caption: 'Гостиная · 26 м²', pose: [1, 2, 0.5] }, { caption: 'Кухня' }],
    map: { rooms: [[[0, 0], [4, 0], [4, 3]]], walls: [[0, 0, 4, 0]], windows: [] } };
  const { id } = media.create(ME, 'walk', plan);
  assert.equal(media.readyToStart(ME, id), false);
  media.addFrame(ME, id, 0, jpeg());
  media.addFrame(ME, id, 1, jpeg());
  assert.equal(media.readyToStart(ME, id), true);
  assert.equal(media.start(ME, id, { paid: 2, ip: '1.2.3.4' }).status, 'queued');
  await media.idle();
  const done = media.status(ME, id);
  assert.equal(done.status, 'done');
  assert.deepEqual(done.files, ['walk.mp4', 'walk-4k.mp4', 'track.json', 'stills-0000.jpg', 'stills-0001.jpg']);
  assert.equal(gpu.jobs[id].command, 'walk');
  assert.ok(gpu.jobs[id].cleaned);
  const sent = JSON.parse(gpu.jobs[id].files['plan.json']);
  assert.equal(sent.title, 'Квартира у моря');
  assert.equal(sent.shots[0].caption, 'Гостиная · 26 м²');
  assert.deepEqual(sent.shots[0].pose, [1, 2, 0.5]);
  const video = media.file(ME, id, 'walk.mp4');
  assert.equal(video.type, 'video/mp4');
  assert.ok(video.size > 100);
  assert.throws(() => media.file(ME, id, 'plan.json'), /не готов/);
  assert.throws(() => media.file(OTHER, id, 'walk.mp4'), /Нет такого задания/);
});

test('улучшение до 4K: картинки → out‑файлы; без видео задание всё равно готово', async () => {
  media.setTransport(fakeGPU(), 2);
  const { id } = media.create(ME, 'enhance', { width: 2560 });
  media.addFrame(ME, id, 0, jpeg());
  media.start(ME, id);
  await media.idle();
  assert.deepEqual(media.status(ME, id).files, ['out-0000.jpg']);
  assert.equal(media.file(ME, id, 'out-0000.jpg').type, 'image/jpeg');
});

test('сбой на видеокарте — понятная причина и возврат кредитов', async () => {
  const refunds = [];
  media.onFailure((job) => refunds.push([job.kind, job.paid]));
  media.setTransport(fakeGPU({ fail: true }), 2);
  const { id } = media.create(ME, 'walk', {});
  media.addFrame(ME, id, 0, jpeg()); media.addFrame(ME, id, 1, jpeg());
  media.start(ME, id, { paid: 2 });
  await media.idle();
  const s = media.status(ME, id);
  assert.equal(s.status, 'failed');
  assert.match(s.error, /кредиты не списаны/);
  assert.deepEqual(refunds.at(-1), ['walk', 2]);
  media.onFailure(null);
});

test('план чистится: только числа и короткие строки, лишнее отбрасывается', () => {
  const p = media.cleanPlan('walk', { scene: 'exterior', vfov: 999, seconds: -5, title: 'x'.repeat(200), brand: '\u0000Бренд',
    shots: Array.from({ length: 30 }, () => ({ caption: 'a\nb', pose: ['1', 2, 'зло'] })), map: { rooms: [[[0, 0], [1e9, 0]]], walls: [[1, 2, 3]] }, evil: '$(rm -rf)' });
  assert.equal(p.scene, 'exterior');
  assert.equal(p.vfov, 120);
  assert.equal(p.seconds, 3);
  assert.equal(p.title.length, 60);
  assert.equal(p.brand, 'Бренд');
  assert.equal(p.shots.length, media.KINDS.walk.max);
  assert.equal(p.shots[0].caption, 'a b');
  assert.deepEqual(p.shots[0].pose, [1, 2, 0]);
  assert.equal(p.map, undefined);           // комната из двух точек — не комната
  assert.equal(p.evil, undefined);
  assert.deepEqual(media.cleanPlan('enhance', { width: 12345 }), { width: 3840 });
});

test('чужое задание не видно; мусор и лишние кадры отклоняются; неизвестное задание — нет', () => {
  media.setTransport(fakeGPU(), 2);
  assert.throws(() => media.create(ME, 'mine-bitcoin', {}), /Неизвестное задание/);
  const { id } = media.create(ME, 'enhance', {});
  assert.throws(() => media.status(OTHER, id), /Нет такого задания/);
  assert.throws(() => media.status(ME, '../../etc/passwd'), /Нет такого задания/);
  assert.throws(() => media.addFrame(ME, id, 0, Buffer.from('not a jpeg'.repeat(200))), /JPEG/);
  assert.throws(() => media.addFrame(ME, id, media.KINDS.enhance.max, jpeg()), /номер кадра/);
  assert.throws(() => media.addFrame(ME, id, 0, jpeg(media.MAX_FRAME_BYTES)), /JPEG/);
});

test('примерка отделки: цвета — только #RRGGBB, пол — из списка, по одному фото', async () => {
  assert.deepEqual(media.cleanPlan('finish', { walls: 'b7c4a8', ceiling: '#fff', floor: 'oak', declutter: 'yes', hfov: 5 }),
    { walls: '#B7C4A8', ceiling: null, floor: 'oak', declutter: false, hfov: 40 });
  assert.equal(media.cleanPlan('finish', { floor: '../../etc' }).floor, null);
  media.setTransport(fakeGPU(), 2);
  const { id } = media.create(ME, 'finish', { walls: '#A9B79E', floor: 'walnut' });
  media.addFrame(ME, id, 0, jpeg());
  assert.throws(() => media.addFrame(ME, id, 1, jpeg()), /номер кадра/);
  media.start(ME, id);
  await media.idle();
  assert.deepEqual(media.status(ME, id).files, ['out-0000.jpg']);
});

test('цены видеокарты: прогулка — 1 кредит за 4 кадра, примерка и 4K — бесплатная квота в день, потом 1 кредит', async () => {
  const billing = await import('../src/billing.js');
  assert.equal(billing.price('walk', { frames: 8 }), 2);
  assert.equal(billing.price('walk', { frames: 5 }), 2);
  assert.equal(billing.price('walk', { frames: 3 }), 1);
  assert.equal(billing.price('photo3d'), 6);
  assert.equal(billing.FREE_PER_DAY.finish, 10);
  assert.equal(billing.FREE_PER_DAY.enhance, 20);
  const saved = process.env.BILLING_ENABLED;
  process.env.BILLING_ENABLED = '1';
  try {
    billing.reset();
    const ID = '00000000-0000-4000-8000-000000000555';
    billing.account(ID, '9.9.9.9', { attested: true });
    for (let i = 0; i < 10; i++) assert.equal(billing.charge(ID, 'finish'), 0);
    const before = billing.account(ID).credits;
    assert.equal(billing.charge(ID, 'finish'), 1);
    assert.equal(billing.account(ID).credits, before - 1);
    // Неудачная бесплатная примерка не тратит квоту.
    billing.reset();
    billing.account(ID, '9.9.9.9', { attested: true });
    billing.charge(ID, 'enhance');
    billing.refund(ID, 'enhance', 0);
    for (let i = 0; i < 20; i++) assert.equal(billing.charge(ID, 'enhance'), 0);
    assert.equal(billing.charge(ID, 'enhance'), 1);
  } finally {
    if (saved === undefined) delete process.env.BILLING_ENABLED; else process.env.BILLING_ENABLED = saved;
  }
});
