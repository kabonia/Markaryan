// Договор с приложениями, которые уже у людей (сборка 283 и старше): сервер обновляется раньше них, поэтому маршруты, коды
// ответов и поля, которые они читают, остаются на месте, а новое только добавляется. Если этот тест упал, прежняя сборка
// чего‑то лишится: вернуть поле, а не править образец.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import { startServer, install } from './with-server.js';

const [ME, WIFE, NEW] = [install(283), install(284), install(285)];
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0, 0, 16]), Buffer.from('JFIF\0'), Buffer.alloc(3000, 7), Buffer.from([0xff, 0xd9])]);
const IMAGE = JPEG.toString('base64');
const USDZ = Buffer.concat([Buffer.from('PK\x03\x04'), Buffer.alloc(5000, 3)]);
const HEADERS = { 'X-App-Language': 'ru', 'X-App-Pricing': '2', 'X-App-Channel': 'appstore', 'User-Agent': 'Markaryan/283 CFNetwork/3860.100 Darwin/25.0.0' };

/** ИИ, который отвечает по делу: вопрос, дизайн, чек, поиск цен, картинка, голос. */
async function provider(t) {
  const reply = { say: 'Двенадцать метров.', actions: [{ name: 'open.tab', args: [{ name: 'tab', value: 'work' }] }], remember: [], forget: [], expectReply: false, emotion: 'neutral', addressed: true };
  const price = { items: [{ n: 1, name: 'Клей', kind: 'material', unit: 'мешок', quantity: 5, low: 400, typical: 500, high: 600, example: 'Клей 25 кг', sources: ['https://example.test/kley'] }] };
  const fake = http.createServer(async (req, res) => {
    let raw = ''; for await (const chunk of req) raw += chunk;
    const send = (body) => { res.writeHead(200, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(body)); };
    if (req.method === 'GET') return send({ data: [] });
    const body = JSON.parse(raw);
    if (req.url.endsWith('/audio/speech')) { res.writeHead(200, { 'Content-Type': 'audio/mpeg' }); return res.end(Buffer.concat([Buffer.from([0xff, 0xfb, 0x90, 0xc4]), Buffer.alloc(4000, 5)])); }
    if (req.url.endsWith('/images')) return send({ data: [{ b64_json: IMAGE }], usage: { cost: 0.05 } });
    const name = body.response_format?.json_schema?.name;
    if (body.stream && !name) {
      res.writeHead(200, { 'Content-Type': 'text/event-stream' });
      return res.end('data: {"choices":[{"delta":{"content":"Клади "}}]}\n\ndata: {"choices":[{"delta":{"content":"ровно."}}]}\n\ndata: {"choices":[],"usage":{"cost":0.001}}\n\ndata: [DONE]\n\n');
    }
    const content = !name ? (String(body.model).includes(':online') ? JSON.stringify(price) : 'Клади плитку ровно.')
      : JSON.stringify(name === 'receipt' ? { total: 1234 } : name === 'design_proposal' ? { title: 'Кухня', items: [] } : reply);
    send({ model: body.model, choices: [{ finish_reason: 'stop', message: { content } }], usage: { cost: 0.002 } });
  });
  await new Promise((resolve) => fake.listen(0, '127.0.0.1', resolve));
  t.after(() => { fake.closeAllConnections(); fake.close(); });
  return `http://127.0.0.1:${fake.address().port}/or`;
}

const kind = (v) => (v === null ? 'null' : Array.isArray(v) ? 'list' : typeof v);
/** Чего нет в ответе по образцу: '' — строка, 0 — число, false — да/нет, null — поле есть с любым значением, [x] — список таких. */
function lacks(sample, answer, at = '') {
  if (sample === null) return answer === undefined ? [`${at}: нет`] : [];
  if (kind(sample) !== kind(answer)) return [`${at}: ${answer === undefined ? 'нет' : `${kind(answer)} вместо ${kind(sample)}`}`];
  if (Array.isArray(sample)) return sample.length ? (answer.length ? answer.flatMap((item, i) => lacks(sample[0], item, `${at}[${i}]`)) : [`${at}: пустой список`]) : [];
  return typeof sample === 'object' ? Object.keys(sample).flatMap((key) => lacks(sample[key], answer[key], `${at}.${key}`)) : [];
}

const PRODUCT = { id: '', title: '', titleEn: '', plan: null, credits: 0, rub: 0, usd: 0, apple: '', days: null, grants: null, includes: null };
const ACCOUNT = { enabled: false, code: '', credits: 0, plan: null, autopay: null, packs: {}, helperFreePerDay: 0, freePerDay: { helper: 0 }, smetaMaxPages: 0, textPerPage: 0, welcomePending: false, freeUsed: {},
  prices: { helper: 0, tts: 0, assistant: 0, chat: 0, material: 0, priceEstimate25: 0, imageEdit: 0, image: 0, vision: 0, json: 0, smeta: 0, smetaPage: 0, houseRoof: 0, houseScan: 0, photo3d: 0, walk4: 0, enhance: 0, finish: 0 },
  trial: { days: 0, credits: 0 }, products: [PRODUCT], payUrl: null };
const PRICING = { version: 0, fromBuild: 0, defaultEngine: '', frames: {}, framesExact: {}, redrawsFree: false, userRedraw: false, userRedrawHours: 0, defaultModel: '', json: {}, vision: 0, chat: 0, priceEstimate25: 0, priceEstimateBy: [0], smetaFrom: 0, smetaQuote: false,
  gpu: { rubPerMin: 0, photo3dBaseMin: 0, photo3dMinPerImage: 0, walkRubPerFrame: 0, walkRubPerTask: 0 } };
const FRAME = { image: '', engine: '', title: '', chargedCredits: 0, paidCredits: 0, frame: '', balance: 0 };
const REPLY = { say: '', actions: [{ name: '', args: {} }], remember: [], forget: [], expectReply: false, emotion: '' };
const OBJECT = { code: '', version: 0, workspace: { id: '', name: '' }, updatedAt: '', members: 0, owner: false };
const TICKET = { id: '', number: 0, topic: '', topicTitle: '', feature: null, status: '', createdAt: '', updatedAt: '', messages: [{ from: '', text: '', at: '', photo: false, credits: null }] };
const TENDER = { id: '', url: '', title: '', city: '', createdAt: '', closed: false, winner: null, chosenAt: null, reviewFrom: null, lines: [{ i: 0, name: '', unit: '', quantity: 0, market: null }],
  bids: [{ id: '', contractorId: '', name: '', company: null, phone: '', trades: [], prices: [0], total: 0, missing: 0, days: null, warrantyMonths: null, start: null, comment: null, at: '', rating: null, contractorUrl: '', works: 0 }] };
const RANGE = { low: 0, typical: 0, high: 0 };
const ESTIMATE = { title: '', city: '', createdAt: '', object: { name: '', type: '', area: 0, floors: 0, summary: '' }, sections: [{ title: '', works: RANGE, materials: RANGE, machines: RANGE, items: [{}] }],
  materials: [{ key: '', name: '', unit: '', quantity: 0 }], machines: [], totals: { low: { total: 0 }, typical: { works: 0, materials: 0, machines: 0, total: 0 }, high: { total: 0 } }, options: {}, assumptions: [''], discrepancies: [], sources: [], unpriced: 0 };

test('сборка 283: те же маршруты, коды и поля', async (t) => {
  const old = new Date(Date.now() - 40 * 86_400_000).toISOString();
  const account = (code, extra) => ({ code, createdAt: old, welcomePending: false, netRub: 50_000, costRub: 0, freeRub: 0, ...extra });
  const server = await startServer(t, {
    env: { BILLING_ENABLED: '1', ATTEST_MODE: 'off', TENDER_REVIEW_DAYS: '0', AI_PROVIDERS: 'openrouter', OPENROUTER_API_KEY: 'sk', OPENROUTER_BASE: await provider(t), PUBLIC_URL: 'https://s.example.test', LIMIT_PER_MINUTE: '1000' },
    files: {
      'billing.json': { accounts: { [ME]: account('SP-283', { credits: 900, packs: { json: 2 } }), [WIFE]: account('SP-284', { credits: 40, plan: { id: 'pro', until: new Date(Date.now() + 9e8).toISOString(), productId: 'pro_month' } }) }, refs: {}, welcome: {} },
      // Цены моделей живой сервер скачивает и держит на диске.
      'model-prices.json': { at: old, prices: Object.fromEntries([['anthropic/claude-haiku-5.5', 1, 5], ['anthropic/claude-sonnet-5.5', 3, 15], ['anthropic/claude-opus-5.5', 5, 25]].map(([id, p, c]) => [id, { prompt: p / 1e6, completion: c / 1e6, request: 0 }])) },
    },
  });
  const wrong = [];
  /** Запрос приложения: код — точно, поля — по образцу; строка вместо образца — вид ответа. */
  const app = async (name, id, method, address, body, status, sample, headers = {}) => {
    const r = await server.api(id, method, address, body, { ...HEADERS, ...headers });
    const type = (r.headers.get('content-type') || '').split(';')[0];
    const bad = r.status !== status ? [`код ${r.status} вместо ${status}: ${JSON.stringify(Buffer.isBuffer(r.body) ? type : r.body).slice(0, 200)}`] : typeof sample === 'string' ? (type === sample ? [] : [`${type} вместо ${sample}`]) : lacks(sample, r.body);
    wrong.push(...bad.map((x) => `${name}${x.startsWith('.') ? '' : ' — '}${x}`));
    return r.body;
  };
  const ERROR = { error: '' };

  await app('живой ли', null, 'GET', '/health', undefined, 200, { ok: false });
  await app('баланс', ME, 'GET', '/v1/billing/me', undefined, 200, { ...ACCOUNT, pricing: PRICING });
  await app('баланс, прежние цены', ME, 'GET', '/v1/billing/me', undefined, 200, ACCOUNT, { 'X-App-Pricing': '', 'User-Agent': 'Markaryan/131 CFNetwork/1' });
  await app('подписка', WIFE, 'GET', '/v1/billing/me', undefined, 200, { plan: { id: '', until: '', productId: '' } });
  await app('новичок', NEW, 'GET', '/v1/billing/me', undefined, 200, { code: '', credits: 0 });
  await app('возможности', ME, 'GET', '/v1/ai/capabilities', undefined, 200, { chat: false, vision: false, imageGenerate: false, imageEdit: [''], imageEngines: [{ id: '', title: '' }], providers: [''], designModels: [], renderModels: [{ id: '', title: '' }], rate: { perMinute: 0, perMinutePaid: 0 }, recipe: 0,
    remaining: { chat: 0, json: 0, vision: 0, imageEdit: 0, image: 0, smeta: 0, smetaQuote: 0, assistant: 0, tts: 0, scanDetails: 0 }, features: { chat: false, design: false, priceEstimate: false, assistant: false, tts: false, scanDetails: false, material: false, roof: false, imageEdit: false, image: false, smeta: false, houseScan: false, cadExport: false } });

  // Помощник, чат, голос.
  const ask = { text: 'сколько плитки', history: [], memory: ['Зовут Анна'], screen: { id: 'home', title: 'Дом', details: 'объект' }, tools: [{ name: 'open.tab', description: 'Открыть вкладку', args: { tab: 'string' } }], persona: { voice: 'female', name: 'Ника', address: null }, language: 'ru', requestKey: 'k1' };
  await app('помощник', ME, 'POST', '/v1/ai/assistant', { ...ask, capabilities: ['ignore', 'results', 'app'], app: 'Объект «Дом»' }, 200, { ...REPLY, addressed: false, capabilities: [''] });
  await app('помощник, второй круг', ME, 'POST', '/v1/ai/assistant', { ...ask, capabilities: ['ignore', 'results', 'app'], requestKey: 'k2', parentKey: 'k1', results: [{ name: 'open.tab', ok: true, text: '' }], spoken: 'Открываю' }, 200, REPLY);
  await app('помощник, прежняя сборка', WIFE, 'POST', '/v1/ai/assistant', { ...ask, requestKey: 'k3' }, 200, REPLY);
  await app('чат', WIFE, 'POST', '/v1/ai/chat', { system: 'Помощник', messages: [{ role: 'user', text: 'Как класть плитку?' }], maxTokens: 500, tier: 'helper', requestKey: 'c1' }, 200, { text: '' });
  const stream = await app('чат по словам', WIFE, 'POST', '/v1/ai/chat', { system: 'Помощник', messages: [{ role: 'user', text: 'Как?' }], maxTokens: 500, stream: true, tier: 'helper' }, 200, 'text/event-stream', { Accept: 'text/event-stream' });
  assert.match(String(stream), /^data: \{"delta":"Клади "\}\n\ndata: \{"delta":"ровно\."\}\n\ndata: \{"done":true/);
  const speech = { text: 'Двенадцать метров.', voice: 'female', speed: 1, language: 'ru', emotion: 'good', lock: true };
  const sound = await app('голос', ME, 'POST', '/v1/ai/tts', speech, 200, 'audio/mpeg');
  assert.ok(sound.length >= 4000, 'звук приходит целиком');
  await app('голос, сборка 282', WIFE, 'POST', '/v1/ai/tts', { ...speech, lock: undefined, prefer: '0123456789ab' }, 200, 'audio/mpeg');

  // Дизайн, разбор фото, рендер, цены.
  const design = (name, requestKey, image) => ({ system: 'Ты дизайнер.', messages: [{ role: 'user', text: 'Кухня', ...(image ? { image } : {}) }], name, description: 'd', schema: { type: 'object', properties: { title: { type: 'string' } } }, maxTokens: 4000, requestKey });
  await app('дизайн', ME, 'POST', '/v1/ai/json', design('design_proposal', 'd1'), 200, { json: { title: '' }, model: '' });
  await app('дизайн, тот же ключ', ME, 'POST', '/v1/ai/json', design('design_proposal', 'd1'), 200, { json: { title: '' }, model: null });
  await app('чек', ME, 'POST', '/v1/ai/json', design('receipt', 'd2', IMAGE), 200, { json: { total: 0 }, model: null });
  const frame = (requestKey) => ({ image: IMAGE, prompt: 'photoreal', facts: 'wall 3 m', recipe: { version: 1, room: 'living', style: 'modern', aspect: '4:3', resolution: '2K', roles: [], light: 'day' }, engine: 'auto', size: '2048x1536', aspectRatio: '4:3', resolution: '2K', seed: 7, requestKey });
  await app('рендер', ME, 'POST', '/v1/ai/image-edit', frame('f1:a1'), 200, FRAME);
  await app('рендер, вторая попытка', ME, 'POST', '/v1/ai/image-edit', frame('f1:a2'), 200, FRAME);
  await app('рендер, возврат', ME, 'POST', '/v1/ai/render/reject', { requestKey: 'f1:a1', reason: 'geometry' }, 200, { refundedCredits: 0, balance: 0 });
  await app('картинка', ME, 'POST', '/v1/ai/image', { prompt: 'кухня', aspectRatio: '1:1', requestKey: 'i1' }, 200, { image: '', engine: '', title: '' });
  await app('цены рынка', ME, 'POST', '/v1/ai/price-estimate', { city: 'Сочи', items: [{ id: '1', name: 'Клей плиточный', unit: 'мешок', quantity: 5 }], requestKey: 'p1' }, 200, { city: '', updatedAt: '', items: [{ name: '', unit: '', quantity: 0, low: 0, typical: 0, high: 0, example: '', kind: '', sources: [] }] });
  await app('история', ME, 'GET', '/v1/billing/history?limit=30', undefined, 200, { operations: [{ id: '', at: '', type: '', kind: '', title: '', credits: 0, refunded: 0, status: '', net: 0 }], next: null, month: { from: '', spent: 0, returned: 0, added: 0 }, balance: 0 });
  await app('восстановить покупки', ME, 'POST', '/v1/billing/apple', { transactions: ['не‑подпись'] }, 200, { results: [{ status: '', error: '' }], me: ACCOUNT });
  await app('автопродление', WIFE, 'POST', '/v1/billing/autopay', { on: false }, 200, ACCOUNT);

  // Общий объект.
  const workspace = { id: 'AAAAAAAA-0000-4000-8000-00000000000A', name: 'Дом' };
  const { code } = await app('поделиться объектом', ME, 'POST', '/v1/objects', { workspace }, 200, { code: '', version: 0 });
  await app('открыть по коду', WIFE, 'GET', `/v1/objects/${code}`, undefined, 200, OBJECT);
  await app('отправить правку', WIFE, 'PUT', `/v1/objects/${code}`, { baseVersion: 1, workspace: { ...workspace, name: 'Дом у реки' } }, 200, { code: '', version: 0, updatedAt: '' });
  await app('правка разошлась', ME, 'PUT', `/v1/objects/${code}`, { baseVersion: 1, workspace }, 200, { code: '', conflict: true, version: 0, workspace: { id: '' } });
  await app('выйти', WIFE, 'POST', `/v1/objects/${code}/leave`, {}, 200, { ok: true });
  await app('чужой код', WIFE, 'GET', '/v1/objects/ZZZZZZZZ', undefined, 404, ERROR);

  // Ссылки, запрос цен, поддержка, прочее.
  const share = await app('ссылка', ME, 'POST', '/v1/share', { title: 'Дом', text: 'КОМНАТЫ\nКухня 12 м²', images: [IMAGE] }, 200, { id: '', url: '', days: 0 });
  await app('страница ссылки', null, 'GET', `/s/${share.id}`, undefined, 200, 'text/html');
  await app('снимок ссылки', null, 'GET', `/s/${share.id}/0.jpg`, undefined, 200, 'image/jpeg');
  const model = await app('модель ссылкой', ME, 'PUT', '/v1/share/model?title=%D0%94%D0%BE%D0%BC', USDZ, 200, { id: '', url: '', days: 0 }, { 'Content-Type': 'model/vnd.usdz+zip' });
  await app('снимок модели', ME, 'PUT', `/v1/share/model/${model.id}/poster`, JPEG, 200, { ok: true }, { 'Content-Type': 'image/jpeg' });
  await app('страница модели', null, 'GET', `/m/${model.id}`, undefined, 200, 'text/html');
  await app('файл модели', null, 'GET', `/m/${model.id}.usdz`, undefined, 200, 'model/vnd.usdz+zip');
  const walk = await app('прогулка ссылкой', ME, 'POST', '/v1/share/walk', { title: 'Прогулка', lang: 'ru', frames: [{ image: IMAGE, room: 'Кухня' }, { image: IMAGE, room: '' }] }, 200, { id: '', url: '', days: 0 });
  await app('страница прогулки', null, 'GET', `/w/${walk.id}`, undefined, 200, 'text/html');
  const lines = [{ name: 'Штукатурка', unit: 'м²', quantity: 40, market: 700 }, { name: 'Стяжка', unit: 'м²', quantity: 30 }];
  const tender = await app('запрос цен', ME, 'POST', '/v1/tenders', { title: 'Ремонт кухни', about: '', city: 'Сочи', lines }, 200, { id: '', url: '', lines: 0, received: 0 });
  await app('страница запроса', null, 'GET', `/t/${tender.id}`, undefined, 200, 'text/html');
  await app('предложение мастера', null, 'POST', `/t/${tender.id}`, new URLSearchParams({ name: 'Иван', phone: '+7 900 111-22-33', company: 'ООО', p0: '650', p1: '900', days: '20', warranty: '24', start: 'январь', comment: 'сделаю' }).toString(), 200, 'text/html', { 'Content-Type': 'application/x-www-form-urlencoded' });
  const list = await app('запросы цен', ME, 'GET', '/v1/tenders', undefined, 200, { tenders: [TENDER] });
  await app('выбор мастера', ME, 'POST', `/v1/tenders/${tender.id}/choose`, { bidId: list.tenders[0].bids[0].id }, 200, TENDER);
  await app('приёмка', ME, 'POST', `/v1/tenders/${tender.id}/review`, { items: Array.from({ length: 5 }, () => ({ kind: 'flatness_wall_paint', deviationMm: 1, toleranceMm: 2 })), publish: true, checks: 5, ok: 5, defects: 0 }, 200, { rating: {}, contractorUrl: '' });
  await app('каталог', ME, 'GET', `/v1/contractors?city=${encodeURIComponent('Сочи')}&trade=tiler`, undefined, 200, { contractors: [] });
  const ticket = await app('обращение', ME, 'POST', '/v1/support/tickets', { topic: 'broken', text: 'Не открывается смета', contact: '', screen: 'Смета', appVersion: '3.3 (283)', device: 'iPhone', language: 'ru', photo: IMAGE }, 200, TICKET);
  await app('дописать в обращение', ME, 'POST', `/v1/support/tickets/${ticket.id}/messages`, { text: 'Ещё' }, 200, TICKET);
  await app('обращения', ME, 'GET', '/v1/support/tickets', undefined, 200, { tickets: [TICKET], topics: { broken: '', paid: '', howto: '', payment: '', idea: '', other: '' } });
  await app('согласие', ME, 'POST', '/v1/consent', { version: 1, kind: 'photo', granted: true, at: new Date().toISOString() }, 200, { ok: true });
  await app('отчёт об ошибке', null, 'POST', '/v1/report', { screen: 'Смета', action: 'x', error: 'boom', autoFixed: false, appVersion: '3.3', device: 'iPhone' }, 200, { ok: true });
  await app('смета дома', null, 'POST', '/v1/house/estimate', { length: 10, width: 8, city: 'Воронеж', options: { vat: false, taxMode: 'none', contingencyPct: 5 } }, 200, ESTIMATE);
  await app('навес', null, 'POST', '/v1/metal/estimate', { type: 'canopy', length: 6, width: 4, height: 2.7, roof: 'single', cover: 'polycarb', city: 'Химки', options: { vat: false, taxMode: 'none', contingencyPct: 5 } }, 200, ESTIMATE);
  await app('прайс города', null, 'GET', `/v1/market/price-book?city=${encodeURIComponent('Сочи')}`, undefined, 200, { updatedAt: '', city: '', coverage: '', method: '', lines: [{ code: '', section: '', title: '', unit: '', quantityPerSquareMeter: 0, materialRate: 0, laborRate: 0 }] });
  await app('магазины', null, 'GET', `/v1/market/stores?city=${encodeURIComponent('Сочи')}`, undefined, 200, { stores: [] });
  await app('партнёры', null, 'GET', `/v1/partners?city=${encodeURIComponent('Сочи')}&category=metal`, undefined, 200, { partners: [] });
  await app('скан дома без LiDAR', ME, 'POST', '/v1/ai/house/scans', { bytes: 100, sha256: 'a'.repeat(64), manifest: { frames: 40, lidar: false } }, 422, { error: '', code: '' });
  await app('подлинность', ME, 'POST', '/v1/ai/attest/challenge', {}, 200, { challenge: '' });

  // Отказы — те же коды и текст в `error`.
  await app('нет такого адреса', ME, 'GET', '/v1/nope', undefined, 404, ERROR);
  await app('без номера установки', null, 'GET', '/v1/billing/me', undefined, 400, ERROR);
  await app('не JSON', ME, 'POST', '/v1/ai/chat', '{', 400, ERROR, { 'Content-Type': 'application/json' });
  assert.deepEqual(wrong, []);
  assert.doesNotMatch(server.log, /TypeError|ReferenceError/);
  assert.ok(fs.existsSync(`${server.dir}/billing.json`));
});
