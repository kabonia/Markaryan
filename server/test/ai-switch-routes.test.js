// Выключенная функция: каждый её адрес сразу отвечает 503 понятной фразой, кодом feature_disabled и именем функции,
// ничего не списывая; возможности сервера говорят о ней то же.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { startServer, install } from './with-server.js';
import { FEATURES } from '../src/ai-switch.js';

const ID = '0f8fad5b-d9cb-469f-a165-70867728950e';
/** Чем приложение запускает каждую функцию. */
const ROUTES = {
  chat: ['/v1/ai/chat'], design: ['/v1/ai/json'], priceEstimate: ['/v1/ai/price-estimate'], assistant: ['/v1/ai/assistant'], tts: ['/v1/ai/tts'],
  scanDetails: ['/v1/ai/scan-details'], material: ['/v1/ai/material-identify'], roof: ['/v1/ai/house/roof'], imageEdit: ['/v1/ai/image-edit'], image: ['/v1/ai/image'],
  smeta: ['/v1/ai/smeta', `/v1/ai/smeta/${ID}/start`], houseScan: ['/v1/ai/house/scans'], cadExport: ['/v1/ai/cad/jobs'],
  photo3d: ['/v1/photo3d', `/v1/photo3d/${ID}/start`], media: ['/v1/media', `/v1/media/${ID}/start`],
};
const check = (answer, feature, address) => {
  assert.equal(answer.status, 503, address);
  assert.equal(answer.body.code, 'feature_disabled', address);
  assert.equal(answer.body.disabled, feature, address);
  // Человеку — что случилось, по‑русски и без имён служб; у выключенной руками — и что кредиты целы.
  assert.match(answer.body.error, /^[А-ЯЁ].*(выключен|недоступ).*\.$/s, address);
  assert.doesNotMatch(answer.body.error, /\.env|(?<!\p{L})ключ|настроен|worker|openrouter/iu, address);
};

test('у каждого выключателя есть адреса, и все они отвечают одинаково', async (t) => {
  assert.deepEqual(Object.keys(ROUTES).sort(), [...FEATURES].sort());
  const server = await startServer(t, { env: { BILLING_ENABLED: '1', OPENROUTER_API_KEY: 'test-key', AI_OFF: 'all' } });
  const mine = install(630), before = (await server.api(mine, 'GET', '/v1/billing/me')).body.credits;
  for (const [feature, list] of Object.entries(ROUTES)) for (const address of list) check(await server.api(mine, 'POST', address, {}), feature, address);
  const { features, photo3d, media } = (await server.api(mine, 'GET', '/v1/ai/capabilities')).body;
  assert.ok(FEATURES.every((f) => features[f] === false));
  assert.equal(photo3d, false);
  assert.equal(media, false);
  assert.equal((await server.api(mine, 'GET', '/v1/billing/me')).body.credits, before);
});

test('выключили одну — остальные работают; файл выключателя — без перезапуска', async (t) => {
  const server = await startServer(t, { env: { BILLING_ENABLED: '1', OPENROUTER_API_KEY: 'test-key' } });
  const mine = install(631);
  for (const feature of FEATURES) {
    fs.writeFileSync(path.join(server.dir, 'ai-off.json'), JSON.stringify({ disabled: [feature] }));
    fs.writeFileSync(path.join(server.dir, 'ai-switch.json'), '{}');
    await server.restart();
    check(await server.api(mine, 'POST', ROUTES[feature][0], {}), feature, feature);
    const other = FEATURES.find((f) => f !== feature && f !== 'houseScan' && !ROUTES[f][0].includes('cad') && f !== 'photo3d' && f !== 'media');
    assert.notEqual((await server.api(mine, 'POST', ROUTES[other][0], {})).body.code, 'feature_disabled', `${other} при выключенной ${feature}`);
  }
});

test('нет обработчика или видеокарты — тот же ответ, а не «ошибка сервера»', async (t) => {
  const server = await startServer(t, { env: { BILLING_ENABLED: '1', OPENROUTER_API_KEY: 'test-key', HOUSE_WORKER: 'off', CAD_WORKER: 'off' } });
  const mine = install(632);
  check(await server.api(mine, 'POST', '/v1/ai/house/scans', { manifest: { lidar: true } }), 'houseScan', 'houseScan');
  check(await server.api(mine, 'POST', '/v1/photo3d', {}), 'photo3d', 'photo3d');
  check(await server.api(mine, 'POST', '/v1/media', { kind: 'walk', plan: {} }), 'media', 'media');
});
