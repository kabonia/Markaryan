import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'photo3d-'));
const photo3d = await import('../src/photo3d.js');
const ME = '00000000-0000-4000-8000-000000000301', OTHER = '00000000-0000-4000-8000-000000000302';
const jpeg = (n = 2000) => Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(n, 7)]);

/** «Видеокарта» в памяти: принимает кадры, «собирает» и отдаёт модель. */
function fakeGPU({ fail = false } = {}) {
  const jobs = {};
  return {
    jobs,
    put: async (id, name, file) => { (jobs[id] ??= { images: [] }).images.push([name, fs.statSync(file).size]); },
    run: async (id, scale) => { jobs[id].scale = scale; jobs[id].polls = 0; },
    status: async (id) => {
      const job = jobs[id]; job.polls += 1;
      if (fail) return { stage: 'failed', progress: 0, error: 'съёмка не сошлась' };
      return job.polls < 3 ? { stage: 'densify', progress: 0.5 } : { stage: 'done', progress: 1 };
    },
    get: async (id, file) => { fs.writeFileSync(file, Buffer.concat([Buffer.from('PK'), Buffer.alloc(100)])); },
    clean: async (id) => { jobs[id].cleaned = true; },
  };
}

test('кадры → очередь → видеокарта → модель; кадры удаляются, задание на видеокарте убирается', async () => {
  const gpu = fakeGPU();
  photo3d.setTransport(gpu, 2);
  const { id } = photo3d.create(ME);
  for (let n = 0; n < 14; n++) photo3d.addImage(ME, id, n, jpeg());
  assert.equal(photo3d.status(ME, id).images, 14);
  assert.equal(photo3d.readyToStart(ME, id), true);
  const started = photo3d.start(ME, id, 6.4, { paid: 8, ip: '1.2.3.4' });
  assert.equal(started.status, 'queued');
  await photo3d.idle();
  const done = photo3d.status(ME, id);
  assert.equal(done.status, 'done');
  assert.equal(done.progress, 1);
  assert.equal(gpu.jobs[id].images.length, 14);
  assert.equal(gpu.jobs[id].scale, 6.4);
  assert.ok(gpu.jobs[id].cleaned);
  assert.ok(fs.existsSync(photo3d.modelFile(ME, id)));
  assert.equal(fs.existsSync(path.join(config.dataDir, 'photo3d', id, 'images')), false);
  // Повторный запуск не ставит в очередь второй раз.
  assert.equal(photo3d.readyToStart(ME, id), false);
});

test('чужое задание не видно; мусор, лишние и слишком большие кадры отклоняются', () => {
  photo3d.setTransport(fakeGPU(), 2);
  const { id } = photo3d.create(ME);
  assert.throws(() => photo3d.status(OTHER, id), /Нет такого задания/);
  assert.throws(() => photo3d.addImage(OTHER, id, 0, jpeg()), /Нет такого задания/);
  assert.throws(() => photo3d.status(ME, '../etc/passwd'), /Нет такого задания/);
  assert.throws(() => photo3d.addImage(ME, id, 0, Buffer.from('not a jpeg at all'.repeat(100))), /JPEG/);
  assert.throws(() => photo3d.addImage(ME, id, 0, jpeg(photo3d.MAX_IMAGE_BYTES)), /JPEG/);
  assert.throws(() => photo3d.addImage(ME, id, photo3d.MAX_IMAGES, jpeg()), /номер кадра/);
  assert.throws(() => photo3d.addImage(ME, id, 1.5, jpeg()), /номер кадра/);
  for (let n = 0; n < 5; n++) photo3d.addImage(ME, id, n, jpeg());
  assert.equal(photo3d.readyToStart(ME, id), false);
  assert.throws(() => photo3d.start(ME, id, 3), /хотя бы 12/);
  assert.throws(() => photo3d.modelFile(ME, id), /ещё не готова/);
});

test('сбой на видеокарте: понятная причина и возврат кредитов', async () => {
  const gpu = fakeGPU({ fail: true });
  photo3d.setTransport(gpu, 2);
  const refunds = [];
  photo3d.onFailure((job) => refunds.push([job.installId, job.paid]));
  const { id } = photo3d.create(OTHER);
  for (let n = 0; n < 12; n++) photo3d.addImage(OTHER, id, n, jpeg());
  photo3d.start(OTHER, id, 0, { paid: 8, ip: '5.6.7.8' });
  await photo3d.idle();
  const st = photo3d.status(OTHER, id);
  assert.equal(st.status, 'failed');
  assert.match(st.error, /Не хватило кадров/);
  assert.deepEqual(refunds, [[OTHER, 8]]);
  assert.ok(gpu.jobs[id].cleaned);
});

test('не больше двух сборок одновременно на установку; без видеокарты — понятный отказ', () => {
  photo3d.setTransport(fakeGPU(), 2);
  const who = '00000000-0000-4000-8000-000000000303';
  photo3d.create(who); photo3d.create(who);
  assert.throws(() => photo3d.create(who), /две сборки/);
  photo3d.setTransport(null);
  delete process.env.GPU_HOST;
  assert.throws(() => photo3d.create('00000000-0000-4000-8000-000000000304'), /недоступна/);
});

test('задание неделю не дождалось видеокарты: уборка возвращает кредиты и удаляет кадры; свежие и чужие — на месте', async () => {
  photo3d.setTransport(fakeGPU(), 2);
  const { id } = photo3d.create(ME);
  const fresh = photo3d.create(OTHER);
  const file = path.join(config.dataDir, 'photo3d', id, 'job.json');
  const old = { ...JSON.parse(fs.readFileSync(file, 'utf8')), status: 'queued', paid: 6, createdAt: new Date(Date.now() - 8 * 86_400_000).toISOString() };
  fs.writeFileSync(file, JSON.stringify(old));
  const back = [];
  photo3d.onFailure((job) => back.push([job.id, job.paid]));
  photo3d.sweep();
  photo3d.onFailure(null);
  photo3d.setTransport(null);
  assert.deepEqual(back, [[id, 6]]);
  assert.throws(() => photo3d.status(ME, id), /Нет такого задания/);
  assert.equal(photo3d.status(OTHER, fresh.id).status, 'uploading');
});
