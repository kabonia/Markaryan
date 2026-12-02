import test from 'node:test';
import assert from 'node:assert/strict';
import { parseLooseJSON } from '../src/util.js';

test('parses fenced JSON', () => {
  assert.deepEqual(parseLooseJSON('```json\n{"a":1}\n```'), { a: 1 });
});
test('parses JSON with text around', () => {
  assert.deepEqual(parseLooseJSON('Вот ответ: {"a":[1,2]} готово'), { a: [1, 2] });
});
test('repairs a cut-off answer', () => {
  const value = parseLooseJSON('{"title":"Санузел","furniture":[{"name":"Унитаз","x":1},{"name":"Рако');
  assert.equal(value.title, 'Санузел');
  assert.equal(value.furniture[0].name, 'Унитаз');
});

test('publicMessage hides providers, keys and codes but keeps user-facing texts', async () => {
  const { ApiError, publicMessage, errorBody, outOfFunds } = await import('../src/util.js');
  // Обычные тексты для человека — как есть.
  assert.equal(publicMessage(new ApiError(429, 'Дневной лимит дизайна исчерпан (100). Попробуйте завтра.')), 'Дневной лимит дизайна исчерпан (100). Попробуйте завтра.');
  assert.equal(publicMessage(new ApiError(402, 'Недостаточно кредитов: нужно 12, на балансе 3. Пополните баланс в Профиле.')).startsWith('Недостаточно кредитов'), true);
  // Провайдеры, ключи и коды — общий текст.
  for (const raw of ['OpenRouter: на счёте закончились кредиты. Пополните баланс.', 'OpenRouter: ключ не подошёл. Проверьте OPENROUTER_API_KEY на сервере.',
    'ИИ временно недоступен (502). Попробуйте через минуту.', 'Сервис ИИ недоступен (ECONNRESET).', 'Nano Banana Pro не вернул картинку.', 'GigaChat временно недоступен (503).']) {
    const text = publicMessage(new ApiError(502, raw));
    assert.doesNotMatch(text, /openrouter|nano banana|gigachat|_KEY|\(\d{3}\)|ECONNRESET/i, raw);
  }
  assert.match(publicMessage(new ApiError(502, 'FLUX отклонил запрос модерацией.')), /проверку содержания/);
  assert.match(publicMessage(new ApiError(429, 'Seedream занят. Попробуйте через минуту.')), /занят/);
  assert.match(publicMessage(outOfFunds('OpenRouter: на счёте закончились кредиты. Пополните баланс.')), /временно недоступен/);
  assert.match(publicMessage(new Error('boom')), /на сервере/);
  // Кредиты вернулись целиком — флаг для приложения.
  const refunded = new ApiError(502, 'ИИ временно недоступен (502).'); refunded.refunded = true;
  assert.deepEqual(errorBody(refunded), { error: 'ИИ временно недоступен. Попробуйте через несколько минут.', refunded: true });
  assert.deepEqual(errorBody(new ApiError(400, 'Нет фото.')), { error: 'Нет фото.' });
});
