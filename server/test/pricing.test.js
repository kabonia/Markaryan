// Цена по размеру задачи: наценка постоянная (+150 % функции, +100 % смета) — от кадра обычной комнаты до панорамы дома
// в 4K, от вопроса до концепции на самой дорогой модели, от 5 до 40 позиций цен, от 12 до 400 фото для 3D; итог — по факту.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'pricing-'));
process.env.BILLING_ENABLED = '1';
const billing = await import('../src/billing.js');
const pricing = await import('../src/pricing.js');
const ID = (n) => `00000000-0000-4000-9000-${String(n).padStart(12, '0')}`;

/** Наценка задачи: выручка (кредиты × 10 ₽) / себестоимость − 1. */
const markupOf = (credits, usd) => (credits * pricing.NET_RUB_PER_CREDIT) / (usd * pricing.RUB_PER_USD) - 1;
// Цены моделей за токен (OpenRouter, 04.12).
const PRICE = {
  opus: { prompt: 4e-6, completion: 20e-6 }, sonnet: { prompt: 2e-6, completion: 10e-6 }, haiku: { prompt: 0.5e-6, completion: 2.5e-6 },
  gpt: { prompt: 16e-6, completion: 60e-6 }, gemini: { prompt: 4e-6, completion: 20e-6 },
};

test('кадр: цена по движку и разрешению, наценка одна и та же — от комнаты в 2K до панорамы дома в 4K', () => {
  for (const model of Object.keys(pricing.FRAME_USD)) {
    for (const resolution of pricing.RESOLUTIONS) {
      const task = { model, resolution, promptChars: 3_000, references: 0 };
      const usd = pricing.estimateUsd('imageEdit', task);
      const credits = pricing.quote('imageEdit', task);
      const markup = markupOf(credits, usd);
      // Меньше 1 кредита не бывает, поэтому дешёвый кадр (≈ 5 ₽) — с наценкой выше; от 4 ₽ — в коридоре правила.
      assert.ok(markup >= 1.5, `${model} ${resolution}: ${Math.round(markup * 100)} %`);
      if (usd * pricing.RUB_PER_USD >= 8) assert.ok(markup <= 2.6, `${model} ${resolution}: ${Math.round(markup * 100)} %`);
    }
  }
  // Панорама 360° в 4K дороже обычного кадра — и стоит дороже; Nano Banana Pro дороже Nano Banana 2.1.
  const q = (model, resolution) => pricing.quote('imageEdit', { model, resolution, promptChars: 3_000 });
  assert.ok(q('google/gemini-3-pro-image', '4K') > q('google/gemini-3-pro-image', '2K'));
  assert.ok(q('google/gemini-nano-banana-2.1', '4K') > q('google/gemini-nano-banana-2.1', '2K'));
  assert.ok(q('google/gemini-3-pro-image', '2K') > q('google/gemini-nano-banana-2.1', '2K'));
  // Длинная инструкция и образцы (свои материалы) учитываются.
  assert.ok(pricing.estimateUsd('imageEdit', { model: 'google/gemini-3-pro-image', resolution: '2K', promptChars: 30_000, references: 4 })
    > pricing.estimateUsd('imageEdit', { model: 'google/gemini-3-pro-image', resolution: '2K', promptChars: 1_000, references: 0 }));
});

test('дизайн, разбор фото, вопрос: цена по модели и объёму — наценка не меняется от Sonnet до самой дорогой модели', () => {
  const sizes = [{ chars: 2_000, images: 0 }, { chars: 15_000, images: 1 }, { chars: 60_000, images: 4 }, { chars: 120_000, images: 4 }];
  for (const kind of ['json', 'vision', 'chat']) {
    for (const [name, price] of Object.entries(PRICE)) {
      let last = 0;
      for (const size of sizes) {
        const task = { price, ...size, maxTokens: 16_000 };
        const usd = pricing.estimateUsd(kind, task);
        const credits = pricing.quote(kind, task);
        const markup = markupOf(credits, usd);
        assert.ok(markup >= 1.5, `${kind} ${name} ${size.chars}: ${Math.round(markup * 100)} %`);
        if (usd * pricing.RUB_PER_USD >= 8) assert.ok(markup <= 2.6, `${kind} ${name} ${size.chars}: ${Math.round(markup * 100)} %`);
        assert.ok(credits >= last, `${kind} ${name}: больше задача — не дешевле`);
        last = credits;
      }
    }
  }
  // Самая дорогая модель дороже дешёвой во столько же раз, во сколько дороже её токены (с точностью до округления).
  const task = (price) => ({ price, chars: 15_000, images: 1 });
  assert.ok(pricing.quote('json', task(PRICE.gpt)) >= 3 * pricing.quote('json', task(PRICE.sonnet)));
});

test('цены рынка: платят только позиции без готовой цены; наценка одна и та же для 5 и для 40 позиций', () => {
  assert.equal(pricing.estimateUsd('priceEstimate', { missing: 0 }), 0);
  for (const missing of [1, 5, 12, 25, 40]) {
    const usd = pricing.estimateUsd('priceEstimate', { missing });
    const markup = markupOf(pricing.quote('priceEstimate', { missing }), usd);
    assert.ok(markup >= 1.5 && (usd * pricing.RUB_PER_USD < 8 || markup <= 2.6), `${missing}: ${Math.round(markup * 100)} %`);
  }
  assert.ok(pricing.quote('priceEstimate', { missing: 40 }) > pricing.quote('priceEstimate', { missing: 25 }));
});

test('видеокарта: фото‑3D по числу фото (12–400), кино‑прогулка по кадрам — наценка не меньше +150 %', () => {
  for (const images of [12, 29, 100, 200, 400]) {
    const usd = pricing.estimateUsd('photo3d', { images });
    const markup = markupOf(pricing.quote('photo3d', { images }), usd);
    assert.ok(markup >= 1.5 && markup <= 2.6, `${images} фото: ${Math.round(markup * 100)} %`);
  }
  assert.ok(pricing.quote('photo3d', { images: 400 }) > 3 * pricing.quote('photo3d', { images: 12 }));
  for (const frames of [4, 8, 24, 48, 96]) {
    const markup = markupOf(pricing.quote('walk', { frames }), pricing.estimateUsd('walk', { frames }));
    assert.ok(markup >= 1.5, `${frames} кадров: ${Math.round(markup * 100)} %`);
  }
});

test('сверка по факту: дешевле оценки — разница назад, дороже — дописывается из запаса; итог всегда с той же наценкой', () => {
  const id = ID(1);
  billing.account(id, '', { attested: true });
  billing.compensate(id, 200, 'test-topup');
  const before = billing.account(id).credits;
  // Оценка — кадр Nano Banana Pro 4K (6 кредитов), а нарисовал запасной движок за $0,064 → итог 2 кредита.
  const units = { v2: true, credits: pricing.quote('imageEdit', { model: 'google/gemini-3-pro-image', resolution: '4K', promptChars: 3_000 }) };
  const paid = billing.chargeCall(id, 'imageEdit', units);
  assert.equal(paid.credits, units.credits);
  const change = billing.settle(id, 'imageEdit', units, 0.064, paid.extraCredits, paid);
  assert.equal(change, -(units.credits - pricing.creditsForUsd('imageEdit', 0.064)));
  assert.equal(billing.account(id).credits, before - pricing.creditsForUsd('imageEdit', 0.064));
  // Концепция оценена в 4 кредита, а модель думала дольше: $0,30 → 7 кредитов — дописано из запаса.
  const design = { v2: true, credits: 4 };
  const call = billing.chargeCall(id, 'json', design);
  const extra = billing.settle(id, 'json', design, 0.30, call.extraCredits, call);
  assert.equal(extra, pricing.creditsForUsd('json', 0.30) - 4);
  for (const usd of [0.064, 0.30]) assert.ok(markupOf(pricing.creditsForUsd('json', usd), usd) >= 1.5);
  // Дописать можно не больше запаса, о котором известно до вызова.
  const capped = billing.chargeCall(id, 'json', design);
  assert.equal(billing.settle(id, 'json', design, 5, capped.extraCredits, capped), capped.extraCredits);
  // Смета: итог по факту с наценкой +100 %.
  const smeta = { pages: 2, v2: true, credits: billing.price('smeta', { pages: 2 }) };
  const job = billing.chargeCall(id, 'smeta', smeta);
  const settled = billing.settle(id, 'smeta', smeta, 0.5, job.extraCredits, job);
  assert.equal(job.credits + settled, pricing.creditsForUsd('smeta', 0.5));
  // +100 % чистыми — в худшем канале (App Store 30 %, кредит 6,5 ₽), а не только на сайте.
  const net = ((job.credits + settled) * billing.CREDIT_FLOOR_RUB) / (0.5 * pricing.RUB_PER_USD) - 1;
  assert.ok(net >= 1.0 && net < 1.25, `смета чистыми в худшем канале: ${Math.round(net * 100)} %`);
});

test('смета: +100 % чистыми в любом канале — расход ИИ не больше половины того, что принесут её кредиты', () => {
  const id = ID(5);
  billing.account(id, '', { attested: true });
  billing.compensate(id, 500, 'test-topup');
  // Новая сборка: потолок — (кредиты + запас) × худшая цена кредита / 2.
  const v2 = { pages: 5, v2: true, credits: billing.price('smeta', { pages: 5 }) };
  const call = billing.chargeCall(id, 'smeta', v2);
  const revenueWorst = (call.credits + call.extraCredits) * billing.CREDIT_FLOOR_RUB;
  assert.ok(call.budgetUsd * pricing.RUB_PER_USD <= revenueWorst / 2 + 1e-6);
  // Старая сборка (без сверки по факту): потолок — только от списанного, без запаса.
  const legacy = billing.chargeCall(id, 'smeta', { pages: 5 });
  assert.ok(legacy.budgetUsd * pricing.RUB_PER_USD <= (legacy.credits * billing.CREDIT_FLOOR_RUB) / 2 + 1e-6);
  // Замер 24.11–02.12: 1 лист — 45 ₽, 5 листов — 104 ₽: итог по факту приносит не меньше +100 % чистыми в худшем канале.
  for (const rub of [45, 104, 800]) {
    const credits = pricing.creditsForRub('smeta', rub);
    assert.ok((credits * billing.CREDIT_FLOOR_RUB) / rub - 1 >= 1.0, `${rub} ₽ → ${credits} кр.`);
  }
});

test('старые сборки: прежняя цена и прежняя доплата (без сверки по факту)', () => {
  const id = ID(2);
  billing.account(id, '', { attested: true });
  billing.compensate(id, 100, 'test-topup');
  const paid = billing.chargeCall(id, 'imageEdit');
  assert.equal(paid.credits, billing.PRICES.imageEdit);
  assert.equal(billing.settle(id, 'imageEdit', undefined, 0.01, paid.extraCredits, paid), 0);
});

test('пакет: единица покрывает обычную задачу, крупнее — разница кредитами', () => {
  const id = ID(3);
  billing.account(id, '', { attested: true });
  billing.compensate(id, 50, 'test-topup');
  const acc = billing.account(id);
  acc.packs = { imageEdit: 3 };
  const normal = billing.chargeCall(id, 'imageEdit', { v2: true, credits: 4 });
  assert.equal(normal.credits, 0);
  assert.equal(normal.pack, true);
  const big = billing.chargeCall(id, 'imageEdit', { v2: true, credits: 6 });
  assert.equal(big.credits, 6 - billing.PRICES.imageEdit);
  assert.equal(acc.packs.imageEdit, 1);
});

test('сервер: новая сборка видит таблицу цен по размеру задачи, старая — прежние цены', async (t) => {
  const port = 18_871;
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'pricing-server-'));
  const child = spawn(process.execPath, ['src/index.js'], { env: { ...process.env, PORT: String(port), DATA_DIR: dir, BILLING_ENABLED: '1', OPENROUTER_API_KEY: 'test', GIGACHAT_AUTH_KEY: '', YANDEX_API_KEY: '', NODE_ENV: 'test' }, stdio: 'pipe' });
  t.after(() => child.kill());
  await new Promise((resolve) => child.stdout.once('data', resolve));
  const headers = (ua) => ({ 'X-Install-ID': '0123456789abcdef0123', ...(ua ? { 'User-Agent': ua } : {}) });
  const fresh = await (await fetch(`http://127.0.0.1:${port}/v1/billing/me`, { headers: headers('Markaryan/140 CFNetwork/3860.700.2 Darwin/25.6.0') })).json();
  assert.equal(fresh.pricing?.version, 3, 'version 3: a free user redraw of a fresh render («…:r1»)');
  assert.equal(fresh.pricing?.userRedraw, true);
  const frames = Object.values(fresh.pricing.frames);
  assert.ok(frames.length > 0 && frames.every((f) => f['4K'] >= f['2K']));
  assert.ok(fresh.pricing.priceEstimate25 > 0 && fresh.pricing.vision > 0);
  const by = fresh.pricing.priceEstimateBy;
  assert.equal(by.length, 41, 'price for 0…40 positions');
  assert.equal(by[25], fresh.pricing.priceEstimate25);
  assert.ok(by[40] > by[25] && by.every((x, n) => n === 0 || x >= by[n - 1]));
  const old = await (await fetch(`http://127.0.0.1:${port}/v1/billing/me`, { headers: headers('Markaryan/129 CFNetwork/3860.700.2 Darwin/25.6.0') })).json();
  assert.equal(old.pricing, undefined);
  assert.equal(old.prices.imageEdit, billing.PRICES.imageEdit);
  // Сборка из Xcode (номер 1), но с новым кодом: приложение само сообщает, что показывает цену по размеру задачи.
  const xcode = await (await fetch(`http://127.0.0.1:${port}/v1/billing/me`, { headers: { ...headers('Markaryan/1 CFNetwork/3860.700.2 Darwin/25.6.0'), 'X-App-Pricing': '2' } })).json();
  assert.equal(xcode.pricing?.version, 3);
});

test('в минус не идём: провайдер без цены в ответе (Hermes) — кредиты по факту не возвращаются', () => {
  const id = ID(4);
  billing.account(id, '', { attested: true });
  billing.compensate(id, 100, 'test-topup');
  const units = { v2: true, credits: 7 };
  const paid = billing.chargeCall(id, 'json', units);
  const before = billing.account(id).credits;
  // Счётчик видел только часть (или ничего): возврата нет, остаётся оценка.
  assert.equal(billing.settle(id, 'json', units, 0, paid.extraCredits, { ...paid, unmetered: true }), 0);
  assert.equal(billing.account(id).credits, before);
  // Тот же вызов целиком через OpenRouter — по факту, лишнее назад.
  const again = billing.chargeCall(id, 'json', units);
  assert.ok(billing.settle(id, 'json', units, 0.05, again.extraCredits, again) < 0);
});

test('в минус не идём: проверка кадра по бюджету учитывает разрешение (4K у Nano Banana Pro ≈ $0,25, а не цена 2K)', async () => {
  const { engineCost } = await import('../src/providers/images.js');
  const pro = { vendor: 'openrouter', model: 'google/gemini-3-pro-image' };
  assert.ok(engineCost(pro, '4K') >= 0.25);
  assert.ok(engineCost(pro, '4K') > engineCost(pro, '2K'));
  // Худший канал (App Store 30 %): кредиты кадра 4K покрывают его даже без запаса на балансе.
  const credits = pricing.quote('imageEdit', { model: pro.model, resolution: '4K', promptChars: 3_000 });
  assert.ok(credits * billing.CREDIT_FLOOR_RUB >= engineCost(pro, '4K') * billing.RUB_PER_USD_COST);
});

test('в минус не идём: цены рынка останавливают поиск, когда бюджет задачи исчерпан (найденное остаётся)', async () => {
  const { priceEstimate, setAsk } = await import('../src/estimate.js');
  const { newMeter, withCost, addCost } = await import('../src/util.js');
  let calls = 0;
  setAsk(async (city, batch) => {
    calls += 1;
    addCost({ cost: pricing.PRICE_SEARCH_USD });
    return batch.map((it) => ({ name: it.name, unit: 'шт', typical: 100, low: 90, high: 120, sources: [{ title: 'магазин', url: 'https://example.com', price: 100 }] }));
  });
  try {
    const stamp = Date.now();
    const items = Array.from({ length: 40 }, (_, i) => ({ name: `Позиция для проверки бюджета ${i} ${stamp}`, unit: 'шт', quantity: 1 }));
    const budget = 3 * pricing.PRICE_SEARCH_USD + 1e-9;
    const meter = newMeter(budget);
    const result = await withCost(meter, () => priceEstimate({ city: 'Сочи', items }));
    // Пачки идут параллельно (до 6): сверх бюджета — не больше одной волны.
    assert.ok(meter.total <= budget + 6 * pricing.PRICE_SEARCH_USD, 'потрачено ' + meter.total);
    assert.ok(calls < 8, 'запросов ' + calls);
    assert.ok(result.items.some((row) => !row.missing), 'найденное возвращается');
  } finally { setAsk(null); }
});

test('фото‑3D: по числу фото у всех сборок (старая цена на 400 фото была в минус)', () => {
  for (const images of [12, 400]) {
    const credits = pricing.quote('photo3d', { images });
    assert.ok(credits * billing.CREDIT_FLOOR_RUB >= pricing.photo3dRub(images), images + ' фото: худший канал покрывает');
  }
});

test('360° и прогулки: 90 кадров стоят ровно себестоимость × 2,5 (дробь копится между кадрами), а не каждый кадр с округлением', () => {
  const id = ID(9);
  billing.account(id, '', { attested: true });
  billing.compensate(id, 1000, 'test-topup');
  const before = billing.account(id).credits;
  const usd = 0.067;
  const units = { v2: true, credits: pricing.creditsForUsd('imageEdit', usd) };
  for (let i = 0; i < 90; i += 1) {
    const paid = billing.chargeCall(id, 'imageEdit', units);
    billing.settle(id, 'imageEdit', units, usd, paid.extraCredits, paid);
  }
  const spent = before - billing.account(id).credits;
  const exact = 90 * pricing.exactCreditsForUsd('imageEdit', usd);
  assert.ok(spent >= exact - 1e-6 && spent <= Math.ceil(exact) + 1, `списано ${spent}, точно ${exact.toFixed(1)}`);
  assert.ok(spent < 90 * units.credits, 'дешевле, чем каждый кадр с округлением вверх');
});
