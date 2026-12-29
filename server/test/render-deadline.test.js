// Кадр без вечного ожидания: ошибка движка — сразу следующий; первый молчит — параллельно подстраховка, берём первый
// готовый, медленный отменяется; общий срок — понятная ошибка «Повторить»; сплоховавший дважды подряд — в конец очереди.
import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { until, freePort } from './with-server.js';

const FAKE = await freePort();
Object.assign(process.env, {
  OPENROUTER_API_KEY: 'sk-or-test', OPENROUTER_BASE: `http://127.0.0.1:${FAKE}/or`, IMAGE_ENGINES: 'openrouter',
  OPENROUTER_IMAGE_MODELS: 'google/slow-image,google/fast-image', OPENAI_API_KEY: '', BFL_API_KEY: '',
  IMAGE_HEDGE_MS: '300', IMAGE_HEDGE_MS_4K: '300', IMAGE_DEADLINE_MS: '700', IMAGE_DEADLINE_MS_4K: '5000', IMAGE_COOLDOWN_MS: '60000', DATA_DIR: './data-test-render-deadline',
});
const { renderWithFallback, imageEngines, orderedEngines, resetEngineHealth, engineHealth, engineCost } = await import('../src/providers/images.js');
const { newMeter, withCost } = await import('../src/util.js');

// Поведение движков по имени модели: задержка ответа, код ошибки (списком — по запросам); `aborted` — сколько запросов закрыто нами раньше ответа.
const plan = {};
const calls = [];
let aborted = 0;
const fake = http.createServer(async (req, res) => {
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  const body = JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}');
  calls.push(body.model);
  const next = plan[body.model] || { ms: 10 };
  const how = Array.isArray(next) ? next.shift() : next;
  let closed = false;
  res.on('close', () => { if (!res.writableEnded) { closed = true; aborted += 1; } });
  await new Promise((resolve) => setTimeout(resolve, how.ms));
  if (closed) return;
  res.writeHead(how.status || 200, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify(how.status ? { error: { message: 'upstream down' } } : { data: [{ b64_json: Buffer.from(body.model).toString('base64') }], usage: { cost: 0.01 } }));
}).listen(FAKE);
test.after(() => fake.close());

const params = { image: 'I'.repeat(2000), prompt: 'photoreal', aspectRatio: '21:9', resolution: '4K' };
const who = (result) => Buffer.from(result.image, 'base64').toString();
const reset = () => { calls.length = 0; aborted = 0; resetEngineHealth(); };

test('ошибка движка — сразу следующий, без ожидания', async () => {
  reset();
  plan['google/slow-image'] = { ms: 10, status: 502 };
  plan['google/fast-image'] = { ms: 10 };
  const stages = [];
  // Подстраховка — через минуту: если бы второй движок ждал её, а не ошибку первого, кадр не успел бы к общему сроку.
  const result = await renderWithFallback(imageEngines(), params, { hedgeMs: 60_000, onStage: (s) => stages.push([s.engine.model, s.hedged]) });
  assert.equal(who(result), 'google/fast-image');
  assert.deepEqual(stages, [['google/slow-image', false], ['google/fast-image', false]]);
});

test('первый молчит — подстраховка следующим движком, медленный отменяется', async () => {
  reset();
  plan['google/slow-image'] = { ms: 3000 };
  plan['google/fast-image'] = { ms: 50 };
  const stages = [];
  const started = Date.now();
  const result = await renderWithFallback(imageEngines(), params, { onStage: (s) => stages.push([s.engine.model, s.hedged]) });
  const took = Date.now() - started;
  assert.equal(who(result), 'google/fast-image');
  assert.ok(took >= 300 && took < 2900, `${took} мс — раньше, чем ответил бы медленный`);
  assert.deepEqual(stages, [['google/slow-image', false], ['google/fast-image', true]]);
  await until(() => aborted === 1);
  assert.equal(aborted, 1, 'медленный запрос закрыт');
  // Один медленный кадр порядка не меняет; второй подряд — движок в конце очереди.
  const order = () => orderedEngines(imageEngines()).map((e) => e.model);
  assert.equal(engineHealth()['openrouter:google/slow-image'].fails, 1);
  assert.deepEqual(order(), ['google/slow-image', 'google/fast-image']);
  await renderWithFallback(imageEngines(), params);
  assert.deepEqual(order(), ['google/fast-image', 'google/slow-image']);
});

test('повтор того же движка: ответил второй запрос — движок здоров; занят — сразу следующий', async () => {
  reset();
  const [first, second] = imageEngines();
  // Срок подстраховки — с запасом на занятую машину: второй запрос успевает ответить раньше третьего.
  plan['google/slow-image'] = [{ ms: 9000 }, { ms: 50 }];
  assert.equal(who(await renderWithFallback([first, first, second], params, { hedgeMs: 1_500 })), 'google/slow-image');
  assert.deepEqual(calls, ['google/slow-image', 'google/slow-image']);
  assert.equal(engineHealth()[first.id].fails, 0);
  calls.length = 0;
  plan['google/slow-image'] = { ms: 10, status: 429 };
  plan['google/fast-image'] = { ms: 10 };
  assert.equal(who(await renderWithFallback([first, first, second], params)), 'google/fast-image');
  assert.deepEqual(calls, ['google/slow-image', 'google/fast-image']);
  // `after` — следующий движок ждёт два срока подстраховки вместо одного.
  reset();
  plan['google/slow-image'] = { ms: 3000 };
  const started = Date.now();
  assert.equal(who(await renderWithFallback([first, { ...second, after: 2 }], params)), 'google/fast-image');
  assert.ok(Date.now() - started >= 600, `${Date.now() - started} мс`);
});

test('запасной не поместился в бюджет рядом с первым — рисует после его ошибки', async () => {
  reset();
  plan['google/slow-image'] = { ms: 500, status: 502 };
  plan['google/fast-image'] = { ms: 10 };
  const result = await withCost(newMeter(engineCost(imageEngines()[0], '4K') * 1.5), () => renderWithFallback(imageEngines(), params));
  assert.equal(who(result), 'google/fast-image');
});

test('общий срок: дольше — 504 «Нажмите ещё раз», все запросы закрыты', async () => {
  reset();
  plan['google/slow-image'] = { ms: 3000 };
  plan['google/fast-image'] = { ms: 3000 };
  const started = Date.now();
  await assert.rejects(renderWithFallback(imageEngines(), params, { deadlineMs: 700 }), (error) => {
    assert.equal(error.status, 504);
    assert.match(error.message, /Нажмите ещё раз/);
    return true;
  });
  assert.ok(Date.now() - started < 2900, `${Date.now() - started} мс`);
  await until(() => aborted === 2);
  assert.equal(aborted, 2);
  // У кадра 4K свой срок, у остальных — общий.
  await assert.rejects(renderWithFallback(imageEngines(), { ...params, resolution: '2K' }), (error) => error.status === 504);
});

test('подряд падающий движок — в конце очереди, пока не остынет', async () => {
  reset();
  plan['google/slow-image'] = { ms: 10, status: 503 };
  plan['google/fast-image'] = { ms: 10 };
  await renderWithFallback(imageEngines(), params);
  await renderWithFallback(imageEngines(), params);
  calls.length = 0;
  const result = await renderWithFallback(imageEngines(), params);
  assert.equal(who(result), 'google/fast-image');
  assert.deepEqual(calls, ['google/fast-image'], 'упавший дважды не задерживает третий кадр');
  assert.deepEqual(orderedEngines(imageEngines()).map((e) => e.model), ['google/fast-image', 'google/slow-image']);
  // Остыл — снова первым (качество по порядку настройки).
  assert.deepEqual(orderedEngines(imageEngines(), 300, Date.now() + 61_000).map((e) => e.model), ['google/slow-image', 'google/fast-image']);
});

test('отказ по смыслу запроса (модерация) не портит здоровье движка', async () => {
  reset();
  plan['google/slow-image'] = { ms: 10, status: 400 };
  plan['google/fast-image'] = { ms: 10 };
  await renderWithFallback(imageEngines(), params);
  await renderWithFallback(imageEngines(), params);
  assert.equal(engineHealth()['openrouter:google/slow-image'], undefined);
});

test('все движки отказали — последняя ошибка', async () => {
  reset();
  plan['google/slow-image'] = { ms: 10, status: 502 };
  plan['google/fast-image'] = { ms: 10, status: 502 };
  await assert.rejects(renderWithFallback(imageEngines(), params), (error) => error.status === 502);
});
