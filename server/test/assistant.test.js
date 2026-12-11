// Голосовой помощник: проверка запроса, подсказка (живая речь, род, обращение, инструменты), фильтр действий и
// аргументов, память без чувствительного; цена и бесплатная квота — общие с помощником.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

process.env.NODE_ENV = 'test';
const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'assistant-'));
process.env.BILLING_ENABLED = '1';
const assistant = await import('../src/assistant.js');
const billing = await import('../src/billing.js');

const TOOLS = [
  { name: 'global.openStudio', description: 'Открыть студию комнаты', args: { room: 'string — комната' } },
  { name: 'studio.removeItem', description: 'Убрать предмет', args: { name: 'string — какой предмет', room: 'string — комната' } },
  { name: 'studio.moveItem', description: 'Сдвинуть предмет', args: { name: 'string — предмет', meters: 'number — на сколько метров', direction: 'string — left|right' } },
  { name: 'studio.setWallLength', description: 'Длина стены', args: { number: 'int — номер стены', meters: 'number — метры' } },
  { name: 'global.darkMode', description: 'Тёмная тема', args: { on: 'bool — включить' } },
];

test('запрос: размеры по договору, обрезка, персона и язык', () => {
  assert.throws(() => assistant.normalize({ text: '   ' }), (e) => e.status === 400);
  const history = Array.from({ length: 20 }, (_, i) => ({ role: i % 2 ? 'assistant' : 'user', text: `реплика ${i} ${'х'.repeat(800)}` }));
  const input = assistant.normalize({
    text: 'а'.repeat(1500), history, memory: Array.from({ length: 60 }, (_, i) => `факт ${i}`),
    screen: { id: 'studio', title: 'Студия', details: 'д'.repeat(5000) },
    tools: [...TOOLS, { name: 'bad name!', description: 'x' }, TOOLS[0]],
    persona: { voice: 'male', name: 'Артём', address: 'ty' }, language: 'en-US', requestKey: 'k1',
  });
  assert.equal(input.text.length, 1000);
  assert.ok(input.history.length <= 12);
  assert.ok(input.history.reduce((t, h) => t + h.text.length, 0) <= 6000);
  assert.match(input.history.at(-1).text, /реплика 19/, 'последние реплики остаются');
  assert.ok(input.memory.length <= 40 && input.memory.join('').length <= 3000);
  assert.equal(input.memory.at(-1), 'факт 59');
  assert.equal(input.screen.details.length, 4000);
  assert.deepEqual(input.tools.map((t) => t.name), TOOLS.map((t) => t.name), 'кривые и повторные имена инструментов выпадают');
  assert.deepEqual(input.persona, { voice: 'male', name: 'Артём', address: 'ty' });
  assert.equal(input.language, 'en');
  assert.equal(input.requestKey, 'k1');
  // Без персоны — женский голос и имя по умолчанию.
  const plain = assistant.normalize({ text: 'привет' });
  assert.equal(plain.persona.voice, 'female');
  assert.ok(plain.persona.name);
  assert.equal(plain.language, 'ru');
});

test('инструменты: не больше 90 и ~14 000 знаков, описания укорачиваются', () => {
  const many = Array.from({ length: 120 }, (_, i) => ({ name: `tool.n${i}`, description: 'о'.repeat(400), args: { a: `string — ${'п'.repeat(200)}` } }));
  const tools = assistant.cleanTools(many);
  assert.ok(tools.length <= 90);
  const size = tools.reduce((t, x) => t + x.name.length + x.description.length + Object.entries(x.args).reduce((a, [k, v]) => a + k.length + v.length + 4, 0) + 8, 0);
  assert.ok(size <= 14_000, `размер ${size}`);
  assert.ok(tools.length >= 60, 'сначала короче описания, а не меньше инструментов');
});

test('подсказка: живая речь, женский и мужской род, обращение, инструменты, язык', () => {
  const female = assistant.systemPrompt(assistant.normalize({ text: 'убери ковёр', tools: TOOLS, persona: { voice: 'female', name: 'Аня' } }));
  assert.match(female, /Ты — Аня/);
  assert.match(female, /женском роде/);
  assert.match(female, /Убрала ковёр из гостиной/);
  assert.match(female, /ОДИН короткий уточняющий вопрос/);
  assert.match(female, /двенадцать квадратов/);
  assert.match(female, /ориентир 2026/);
  assert.match(female, /studio\.removeItem — Убрать предмет\. Аргументы: name \(string — какой предмет\)/);
  assert.match(female, /на «вы»/);
  assert.doesNotMatch(female, /LANGUAGE:/);
  const male = assistant.systemPrompt(assistant.normalize({ text: 'x', persona: { voice: 'male', name: 'Миша', address: 'ty' }, language: 'es' }));
  assert.match(male, /мужском роде/);
  assert.match(male, /Убрал ковёр/);
  assert.doesNotMatch(male, /Убрала|задала вопрос/);
  assert.match(male, /на «ты» — он так попросил/);
  assert.match(male, /LANGUAGE: the user speaks Spanish/);
  const message = assistant.userMessage(assistant.normalize({ text: 'сдвинь диван', memory: ['Зовут Сергей'], screen: { id: 'studio', title: 'Студия: Гостиная', details: 'Диван у окна' }, history: [{ role: 'user', text: 'открой гостиную' }, { role: 'assistant', text: 'Открыла.' }] }));
  assert.match(message, /- Зовут Сергей/);
  assert.match(message, /Экран: «Студия: Гостиная» \(id studio\)\nЧто на нём видно:\nДиван у окна/);
  assert.match(message, /Человек: открой гостиную\nАня \(ты\): Открыла\./);
  assert.match(message, /Человек сейчас сказал: «сдвинь диван»/);
  // Строгая схема: имена инструментов — только присланные.
  const schema = assistant.schema(assistant.cleanTools(TOOLS));
  assert.deepEqual(schema.properties.actions.items.properties.name.enum, TOOLS.map((t) => t.name));
  assert.deepEqual(schema.properties.emotion.enum, ['neutral', 'good', 'sorry', 'excited']);
});

test('подсказка: заметки студии — только когда есть инструменты студии, без выдуманных цен', () => {
  const studio = assistant.systemPrompt(assistant.normalize({ text: 'открой настройки', tools: TOOLS, persona: { voice: 'female', name: 'Аня' } }));
  assert.match(studio, /В СТУДИИ/);
  assert.match(studio, /what = settings, а не профиль/);
  assert.match(studio, /ты цену не называй/);
  assert.match(studio, /studio\.elevateItem/);
  assert.match(studio, /сама не предлагай/);
  const male = assistant.systemPrompt(assistant.normalize({ text: 'x', tools: TOOLS, persona: { voice: 'male', name: 'Миша' } }));
  assert.match(male, /сам не предлагай/);
  assert.doesNotMatch(male, /Убрала|задала вопрос|сама не предлагай/);
  const plain = assistant.systemPrompt(assistant.normalize({ text: 'x', tools: [TOOLS[0], TOOLS[4]], persona: { voice: 'female', name: 'Аня' } }));
  assert.doesNotMatch(plain, /В СТУДИИ/);
});

test('ответ: только присланные инструменты и описанные аргументы, типы, фраза без разметки', () => {
  const input = assistant.normalize({ text: 'открой студию и убери ковёр', tools: TOOLS, memory: ['Зовут Сергей'] });
  const reply = assistant.normalizeReply({
    say: '**Так**, смотрите 😊 — открыла студию и убрала ковёр.\n- готово',
    actions: [
      { name: 'global.openStudio', args: [{ name: 'room', value: 'гостиная' }] },
      { name: 'studio.removeItem', args: [{ name: 'name', value: 'ковёр' }, { name: 'room', value: 'гостиная' }, { name: 'color', value: 'red' }] },
      { name: 'studio.deleteEverything', args: [] },
      { name: 'studio.moveItem', args: [{ name: 'meters', value: '0,5' }, { name: 'direction', value: 'left' }, { name: 'name', value: '' }] },
      { name: 'studio.setWallLength', args: { number: '2.6', meters: 'три' } },
      { name: 'global.darkMode', args: [{ name: 'on', value: 'true' }] },
    ],
    remember: ['Зовут Сергей', 'Ремонт двушки в Сочи', 'Пароль от почты qwerty', 'Карта 4276 1234 5678 9012'],
    forget: [], expectReply: false, emotion: 'joy',
  }, input);
  assert.equal(reply.say, 'Так, смотрите — открыла студию и убрала ковёр. готово');
  assert.deepEqual(reply.actions, [
    { name: 'global.openStudio', args: { room: 'гостиная' } },
    { name: 'studio.removeItem', args: { name: 'ковёр', room: 'гостиная' } },
    { name: 'studio.moveItem', args: { meters: 0.5, direction: 'left' } },
    { name: 'studio.setWallLength', args: { number: 3 } },
    { name: 'global.darkMode', args: { on: true } },
  ]);
  assert.deepEqual(reply.remember, ['Ремонт двушки в Сочи'], 'известное и чувствительное не запоминаем');
  assert.equal(reply.emotion, 'neutral');
  assert.equal(reply.expectReply, false);

  // Длинная фраза — до 700 знаков по концу предложения; уточняющий вопрос ждёт ответа.
  const long = assistant.normalizeReply({ say: 'Это длинное предложение про ремонт. '.repeat(40), actions: [], expectReply: true, emotion: 'sorry' }, input);
  assert.ok(long.say.length <= 700);
  assert.match(long.say, /\.$/);
  assert.equal(long.expectReply, true);
  assert.equal(long.emotion, 'sorry');
  // Только действия — короткое «Готово»; совсем пусто — ошибка (приложение разберёт команду само).
  assert.equal(assistant.normalizeReply({ say: '', actions: [{ name: 'global.openStudio', args: [] }] }, input).say, 'Готово.');
  assert.throws(() => assistant.normalizeReply({ say: ' ', actions: [{ name: 'nope' }] }, input), (e) => e.status === 502);
  // Больше восьми действий не бывает.
  const flood = assistant.normalizeReply({ say: 'ок', actions: Array.from({ length: 20 }, () => ({ name: 'global.openStudio', args: [] })) }, input);
  assert.equal(flood.actions.length, 8);
});

test('типы аргументов и приведение значений', () => {
  assert.equal(assistant.argType('number — метры'), 'number');
  assert.equal(assistant.argType('int — номер'), 'int');
  assert.equal(assistant.argType('bool — да/нет'), 'bool');
  assert.equal(assistant.argType('string — имя'), 'string');
  assert.equal(assistant.argType('что угодно'), 'any');
  assert.equal(assistant.coerce('1,25', 'number'), 1.25);
  assert.equal(assistant.coerce('abc', 'number'), undefined);
  assert.equal(assistant.coerce('да', 'bool'), true);
  assert.equal(assistant.coerce('maybe', 'bool'), undefined);
  assert.equal(assistant.coerce(42, 'string'), '42');
  assert.equal(assistant.coerce(false, 'any'), false);
  assert.equal(assistant.coerce({ a: 1 }, 'any'), undefined);
});

test('цена и бесплатная квота — как у помощника (общая квота дня)', () => {
  billing.reset();
  const id = '00000000-0000-4000-8000-000000000501';
  billing.account(id, '1.2.3.4', { attested: true });
  const free = billing.FREE_PER_DAY.helper;
  // Половину квоты — помощник, остальное — голосовой помощник: всё бесплатно.
  for (let i = 0; i < free; i += 1) assert.equal(billing.chargeCall(id, i % 2 ? 'assistant' : 'helper').credits, 0, `вызов ${i}`);
  const before = billing.account(id).credits;
  const paid = billing.chargeCall(id, 'assistant');
  assert.equal(paid.credits, billing.PRICES.assistant, 'после общей квоты — цена помощника');
  assert.equal(billing.PRICES.assistant, billing.PRICES.helper);
  assert.equal(billing.account(id).credits, before - billing.PRICES.assistant);
  // Сбой ИИ — кредит назад; сбой бесплатного вызова возвращает попытку в общую квоту.
  billing.refund(id, 'assistant', paid.credits, { op: paid.op });
  assert.equal(billing.account(id).credits, before);
  assert.equal(billing.KIND_TITLES.assistant, 'Голосовой помощник');
});

test('вызов ИИ: быстрые модели помощника, низкое размышление, строгая схема с именами инструментов', async () => {
  config.openrouter.apiKey = 'sk-or-test';
  config.openrouter.base = 'https://openrouter.ai/api/v1';
  config.openrouter.assistantModels = ['anthropic/claude-haiku-5.5', 'google/gemini-4-flash'];
  config.openrouter.effort = 'high';
  config.providers = ['openrouter'];
  const sent = [];
  const realFetch = globalThis.fetch;
  globalThis.fetch = async (url, options) => {
    sent.push({ url: String(url), body: JSON.parse(options.body) });
    const content = JSON.stringify({ say: 'Так, открыла студию и убрала ковёр.', actions: [
      { name: 'global.openStudio', args: [{ name: 'room', value: 'гостиная' }] },
      { name: 'studio.removeItem', args: [{ name: 'name', value: 'ковёр' }] },
    ], remember: [], forget: [], expectReply: false, emotion: 'good' });
    return new Response(JSON.stringify({ model: 'anthropic/claude-haiku-5.5', usage: { cost: 0.0004 }, choices: [{ finish_reason: 'stop', message: { content } }] }), { status: 200 });
  };
  try {
    const input = assistant.normalize({ text: 'открой гостиную и убери ковёр', tools: TOOLS, persona: { voice: 'female', name: 'Аня' } });
    const reply = await assistant.ask(input);
    assert.deepEqual(reply, { say: 'Так, открыла студию и убрала ковёр.', actions: [
      { name: 'global.openStudio', args: { room: 'гостиная' } }, { name: 'studio.removeItem', args: { name: 'ковёр' } },
    ], remember: [], forget: [], expectReply: false, emotion: 'good' });
    const [call] = sent;
    assert.equal(call.url, 'https://openrouter.ai/api/v1/chat/completions');
    assert.equal(call.body.model, 'anthropic/claude-haiku-5.5');
    assert.deepEqual(call.body.models, ['google/gemini-4-flash']);
    assert.equal(call.body.reasoning.effort, 'low', 'общий OPENROUTER_EFFORT помощника не замедляет');
    assert.ok(call.body.max_tokens <= 4000);
    assert.equal(call.body.response_format.json_schema.strict, true);
    assert.deepEqual(call.body.response_format.json_schema.schema.properties.actions.items.properties.name.enum, TOOLS.map((t) => t.name));
    assert.match(call.body.messages[0].content, /Ты — Аня/);
    assert.match(call.body.messages[1].content, /Человек сейчас сказал: «открой гостиную и убери ковёр»/);
  } finally {
    globalThis.fetch = realFetch;
    config.openrouter.effort = '';
  }
});
