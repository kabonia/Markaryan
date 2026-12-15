// Скорость рендеров: приложение рисует грани точек 360° и кадры прогулки параллельно и держит темп ниже предела сервера
// «запросов в минуту с установки». Сервер сообщает эти пределы (/v1/ai/capabilities → rate), а 429 за превышение
// помечает code 'busy' — приложение подождёт и повторит тем же ключом, а не покажет точный 3D вместо кадра.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

process.env.DATA_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'render-speed-'));
process.env.LIMIT_PER_MINUTE = '3';
process.env.LIMIT_PER_MINUTE_PAID = '7';
process.env.LIMIT_IMAGE_EDIT_RECIPE = '2';
const { consume, consumePaid, perMinuteLimits } = await import('../src/limits.js');
const { errorBody } = await import('../src/util.js');

test('пределы «в минуту» — для приложения', () => {
  assert.deepEqual(perMinuteLimits(), { perMinute: 3, perMinutePaid: 7 });
});

test('429 за темп — code busy и retryable: приложение повторит после паузы', () => {
  // Темп считается по установке для всех видов вместе (чат, кадры, разбор фото…).
  const id = 'render-speed-burst-01';
  for (let i = 0; i < 3; i += 1) consume('chat', id, '10.0.0.1');
  let caught;
  try { consume('chat', id, '10.0.0.1'); } catch (error) { caught = error; }
  assert.ok(caught, 'the fourth call in a minute is refused');
  assert.equal(caught.status, 429);
  const body = errorBody(caught);
  assert.equal(body.code, 'busy');
  assert.equal(body.retryable, true);
  assert.equal(body.error, 'Слишком много запросов подряд. Подождите минуту.');
  // Оплаченные вызовы — свой, больший предел.
  const paid = 'render-speed-burst-02';
  for (let i = 0; i < 7; i += 1) consumePaid(paid);
  assert.throws(() => consumePaid(paid), (error) => error.status === 429 && errorBody(error).code === 'busy');
});

test('дневной лимит — 429 без busy: повторять бесполезно', () => {
  const id = 'render-speed-daily-01';
  // Квота кадров по рецепту без оплаты — 2 в день (в тесте), темп — 3 в минуту: третий кадр упирается в квоту, а не в темп.
  for (let i = 0; i < 2; i += 1) consume('imageEditRecipe', id, '10.0.1.1');
  let caught;
  try { consume('imageEditRecipe', id, '10.0.1.1'); } catch (error) { caught = error; }
  assert.ok(caught, 'the daily quota is spent');
  assert.equal(caught.status, 429);
  const body = errorBody(caught);
  assert.match(body.error, /Дневной лимит/);
  assert.equal(body.code, undefined);
  assert.equal(body.retryable, undefined);
});
