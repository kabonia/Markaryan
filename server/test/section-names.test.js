// Разделы приложения в ответах сервера: прежним сборкам — прежние названия, новой расстановке — новые.
import test from 'node:test';
import assert from 'node:assert/strict';
import { startServer, install } from './with-server.js';

const agent = (build) => ({ 'User-Agent': `Markaryan/${build} CFNetwork/1568 Darwin/24.0` });
const poor = (server, headers) => server.api(install(620), 'POST', '/v1/ai/image', { prompt: 'светлая кухня' }, { 'X-App-Pricing': '2', ...headers });

test('не хватает кредитов: куда идти за ними — словами своей версии', async (t) => {
  const server = await startServer(t, { env: { BILLING_ENABLED: '1', BILLING_WELCOME: '0', OPENROUTER_API_KEY: 'test-key' } });
  const old = await poor(server, agent(295));
  assert.equal(old.status, 402);
  assert.match(old.body.error, /«Тарифы и баланс»/);
  for (const headers of [{ ...agent(295), 'X-App-Places': '1' }, agent(9000)]) {
    const { body } = await poor(server, headers);
    assert.match(body.error, /«Кредиты»/);
    assert.doesNotMatch(body.error, /Тарифы и баланс/);
  }
  assert.match((await poor(server, {})).body.error, /«Тарифы и баланс»/);
});
