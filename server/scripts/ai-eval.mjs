#!/usr/bin/env node
// Эталонные тесты ИИ: одна и та же задача на нескольких моделях → цена ($), время и оценка качества.
// Запуск на сервере (ключи — из окружения, как у сервера):
//   node --env-file=.env scripts/ai-eval.mjs --suite audit  --models or:anthropic/claude-sonnet-5.5,or:google/gemini-4-hydrogen,gigachat,yandex --runs 3
//   node --env-file=.env scripts/ai-eval.mjs --suite design --models or:anthropic/claude-opus-5.5,or:anthropic/claude-sonnet-5.5 --runs 3
//   node --env-file=.env scripts/ai-eval.mjs --suite count  --models or:anthropic/claude-opus-5.5,or:google/gemini-4-hydrogen --images ./eval-photos/count
//   node --env-file=.env scripts/ai-eval.mjs --suite prices --models or:anthropic/claude-haiku-5.5 --batch 5 --reasoning low --engine native
//     (так ищет сервер сейчас: плагин web / «:online» — OpenRouter объявил его устаревшим. Новый способ — инструмент
//      openrouter:web_search, модель сама ищет по каждой позиции: добавьте --tool, движок --engine auto|native|exa|parallel,
//      режим --mode (Exa: fast|auto|deep; Parallel: basic|advanced), --results N на поиск, --total N на запрос:
//      node --env-file=.env scripts/ai-eval.mjs --suite prices --models or:deepseek/deepseek-v4.1-flash-1017 --batch 8 --results 10 --strict --reasoning low --tool --engine parallel --runs 3;
//      как смета по документам сейчас — те же флаги без --tool и без --engine)
//   node --env-file=.env scripts/ai-eval.mjs --suite render --models or:black-forest-labs/flux-3-1-image,or:google/gemini-3-pro-image --images ./eval-photos/rooms --save ./eval-renders
//     (рендер: цена, время, ошибки — в т.ч. «нет провайдера» при OPENROUTER_DATA_COLLECTION=deny; кадры — в --save,
//      брак геометрии по правилам приложения: python3 -I tools/render-verify/verify.py <--images> <--save>.
//      Свой запрос — --prompt "…"; со словами «3D render» сервер добавит правила точного 3D-эскиза, иначе — правила фото.)
//   node scripts/ai-eval.mjs --selftest            (без сети: проверка оценщиков)
// Модель: or:<id OpenRouter> | gigachat | yandex. GigaChat и Yandex цену не сообщают: укажите тариф --rub1k-gigachat 1.5
// (₽ за 1000 токенов) — посчитаем по оценке токенов (≈2,5 знака на токен). Итог — таблица и --out файл JSON.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const FIX = path.join(here, 'eval-fixtures');
const args = process.argv.slice(2);
const opt = {};
for (let i = 0; i < args.length; i += 1) {
  if (!args[i].startsWith('--')) continue;
  const key = args[i].slice(2);
  if (i + 1 < args.length && !args[i + 1].startsWith('--')) { opt[key] = args[i + 1]; i += 1; } else opt[key] = true;
}
const readFix = (name) => fs.readFileSync(path.join(FIX, name), 'utf8');
const median = (xs) => { const s = [...xs].sort((a, b) => a - b); return s.length ? s[Math.floor((s.length - 1) / 2)] : NaN; };
const round = (v, n = 4) => (Number.isFinite(v) ? Math.round(v * 10 ** n) / 10 ** n : null);

// ---------- оценщики (чистые функции, проверяются --selftest) ----------

/** Аудит сметы санузла: 5 заложенных ошибок обязательны, остальное — бонус. */
export function scoreAudit(result) {
  const text = JSON.stringify(result || {}).toLowerCase().replace(/ /g, ' ');
  const near = (a, b, gap = 220) => new RegExp(`(${a})[\\s\\S]{0,${gap}}(${b})|(${b})[\\s\\S]{0,${gap}}(${a})`).test(text);
  const required = {
    'стяжка в м³ вместо м²': near('стяжк', 'м³|м3|кубометр|единиц'),
    'укладка плитки 25 000 ₽/м²': /25[ \s]?000/.test(text) || near('завыш', 'укладк|облицов|плитк'),
    'двойной счёт плитки (стр. 5 и 6)': /дубл|двойн|повтор/.test(text),
    'нет гидроизоляции': /гидроизоляц/.test(text),
    'нет вывоза мусора': /вывоз|утилизац/.test(text) && /мусор/.test(text),
  };
  const bonus = {
    'грунтовка': /грунт/.test(text),
    'площадь стен занижена': near('площад', 'стен') && /занижен|меньше|не хватает|недостат|больше/.test(text),
    'класс клея для керамогранита': /c1|с1|c2|с2/.test(text) && /клей/.test(text),
    'затирка': /затирк/.test(text),
  };
  const hits = Object.values(required).filter(Boolean).length;
  return { score: hits / 5, hits: `${hits}/5`, missed: Object.keys(required).filter((k) => !required[k]), bonus: Object.keys(bonus).filter((k) => bonus[k]) };
}

/** Дизайн-концепция: правила, которые потом не сможет выполнить раскладчик приложения. */
export function scoreDesign(result, plan) {
  const problems = [];
  const items = Array.isArray(result?.items) ? result.items : [];
  for (const key of ['title', 'summary', 'floor', 'walls', 'ceiling', 'items', 'palette', 'materials', 'budgetMin', 'budgetMax', 'renderPromptEnglish']) {
    if (result?.[key] == null) problems.push(`нет поля ${key}`);
  }
  if (!items.length) problems.push('нет мебели');
  if (items.length > 25) problems.push(`предметов ${items.length} > 25`);
  if ((result?.materials || []).length > 10) problems.push('материалов > 10');
  if ((result?.tips || []).length > 5) problems.push('советов > 5');
  const forbidden = new Set(plan.forbiddenKinds || []);
  const radiatorWalls = new Set((plan.scannedObjects || []).filter((o) => /радиатор/i.test(o.name)).map((o) => o.nearWall));
  let tall = 0;
  const used = {};
  items.forEach((it, i) => {
    const n = i + 1;
    const count = Math.max(1, Number(it.count) || 1);
    if (forbidden.has(it.kind)) problems.push(`#${n} ${it.name}: запрещено в этой комнате (${it.kind})`);
    if (it.target && (it.target < 1 || it.target > items.length || it.target === n)) problems.push(`#${n} ${it.name}: привязка к несуществующему #${it.target}`);
    if (it.kind === 'storage' && Number(it.height) >= 1.8) tall += count;
    if (!['wall', 'corner'].includes(it.placement) || !(it.wall > 0)) return;
    const wall = plan.walls.find((w) => w.number === it.wall);
    if (!wall) { problems.push(`#${n} ${it.name}: нет стены ${it.wall}`); return; }
    // Свободные отрезки стены: двери закрыты всегда; окна — для высокого (выше подоконника) и для всего у стены с радиатором.
    const blocked = (wall.doors || []).map((d) => [d.from, d.to]);
    for (const w of wall.windows || []) {
      if (Number(it.height) > (w.sill ?? 0.8) || radiatorWalls.has(wall.number)) blocked.push([w.from, w.to]);
    }
    blocked.sort((a, b) => a[0] - b[0]);
    const segments = [];
    let at = 0;
    for (const [a, b] of blocked) { if (a > at) segments.push(a - at); at = Math.max(at, b); }
    if (wall.length > at) segments.push(wall.length - at);
    const widest = Math.max(0, ...segments);
    const free = segments.reduce((s, v) => s + v, 0);
    if (Number(it.width) > widest + 0.01) problems.push(`#${n} ${it.name}: ${it.width} м не помещается на стене ${it.wall} (самый длинный свободный отрезок ${round(widest, 2)} м)`);
    if (it.kind === 'storage' && Number(it.height) >= 1.8 && (wall.windows || []).length && plan.walls.some((w) => !(w.windows || []).length)) {
      problems.push(`#${n} ${it.name}: высокий шкаф у стены с окном`);
    }
    used[it.wall] = used[it.wall] || { sum: 0, free };
    used[it.wall].sum += Number(it.width) * count;
  });
  for (const [wall, u] of Object.entries(used)) {
    if (u.sum > u.free + 0.01) problems.push(`стена ${wall}: предметы ${round(u.sum, 2)} м при свободных ${round(u.free, 2)} м`);
  }
  if (tall > 2) problems.push(`высоких шкафов ${tall} > 2`);
  return { score: Math.max(0, 1 - problems.length / 5), problems, items: items.length };
}

/** Счёт по фото: истина — число в имени файла (rebar-47.jpg). */
export function scoreCount(result, truth) {
  const got = Array.isArray(result?.points) ? result.points.length : 0;
  const error = truth ? Math.abs(got - truth) / truth : 1;
  return { score: Math.max(0, 1 - error), got, truth };
}

/** Цены: typical внутри эталонной вилки (±15%), есть ссылка и ссылка на страницу города (по `local` — части адреса). */
export function scorePrices(result, refs, local = []) {
  const rows = Array.isArray(result?.items) ? result.items : [];
  let ok = 0, sourced = 0, city = 0;
  const off = [];
  refs.forEach((ref, i) => {
    const row = rows[i] || {};
    const typical = Number(row.typical);
    const urls = (row.sources || []).map((s) => String(s?.url || '')).filter((u) => /^https?:\/\//.test(u));
    const hasUrl = urls.length > 0;
    if (hasUrl) sourced += 1;
    if (urls.some((u) => local.some((hint) => u.toLowerCase().includes(hint)))) city += 1;
    if (typical >= ref.low * 0.85 && typical <= ref.high * 1.15) ok += 1;
    else off.push(`${ref.name}: ${Number.isFinite(typical) ? typical : '—'} при ${ref.low}–${ref.high}`);
  });
  return { score: refs.length ? ok / refs.length : 0, inRange: `${ok}/${refs.length}`, withLinks: `${sourced}/${refs.length}`, cityLinks: `${city}/${refs.length}`, off };
}

// ---------- вызовы моделей ----------

async function callJSON(spec, { system, messages, schema, name, maxTokens, effort }) {
  const started = Date.now();
  if (spec.startsWith('or:')) {
    const { withCost, newMeter } = await import('../src/util.js');
    const or = await import('../src/providers/openrouter.js');
    const meter = newMeter();
    const meta = {};
    const result = await withCost(meter, () => or.json({ system, messages, schema, name, maxTokens, model: spec.slice(3), meta, effort, anyModel: true }));
    // Ответила не та модель (сработал запасной вариант) — результат не засчитываем этой модели.
    const answered = meta.model && !String(meta.model).startsWith(spec.slice(3)) ? meta.model : null;
    return { result, usd: meter.total, seconds: (Date.now() - started) / 1000, answered };
  }
  const provider = await import(`../src/providers/${spec}.js`);
  const result = await provider.json({ system, messages, schema, name, maxTokens });
  const chars = system.length + JSON.stringify(schema).length + messages.reduce((s, m) => s + String(m.content || '').length, 0) + JSON.stringify(result).length;
  const rub1k = Number(opt[`rub1k-${spec}`]);
  return { result, usd: null, rub: Number.isFinite(rub1k) ? (chars / 2.5 / 1000) * rub1k : null, seconds: (Date.now() - started) / 1000 };
}

async function callPrices(spec, { city, items }) {
  if (!spec.startsWith('or:')) throw new Error('цены с веб-поиском — только через OpenRouter');
  const started = Date.now();
  // Тот же запрос, что у сервера (estimate.pricePrompt). --strict — как смета по документам: не меньше двух источников,
  // typical — медиана города, в ответе остаются только источники с подтверждённой ценой.
  const estimate = await import('../src/estimate.js');
  const { system, content } = estimate.pricePrompt(city, items, { strict: Boolean(opt.strict) });
  const payload = { messages: [{ role: 'system', content: system }, { role: 'user', content }], max_tokens: Number(opt.maxTokens || 10000), usage: { include: true } };
  // Как на сервере: у моделей не Anthropic — самый дешёвый из быстрых поставщиков.
  if (!/^or:anthropic\//.test(spec)) payload.provider = { ...estimate.FAST_CHEAP };
  if (opt.tool) {
    // Инструмент openrouter:web_search: модель сама решает, сколько раз искать (обычно — по позиции); цена поиска — по движку.
    const parameters = { max_results: Number(opt.results || 5) };
    if (opt.engine && opt.engine !== 'auto') parameters.engine = opt.engine;
    if (typeof opt.mode === 'string') parameters.mode = opt.mode;
    if (opt.total) parameters.max_total_results = Number(opt.total);
    if (typeof opt.context === 'string') parameters.search_context_size = opt.context;
    Object.assign(payload, { model: spec.slice(3), tools: [{ type: 'openrouter:web_search', parameters }] });
  } else {
    const web = { id: 'web', max_results: Number(opt.results || 5) };
    if (opt.engine && opt.engine !== 'native') web.engine = opt.engine;
    Object.assign(payload, { model: `${spec.slice(3)}:online`, plugins: [web] });
  }
  if (opt.reasoning) payload.reasoning = { effort: opt.reasoning, exclude: true };
  const base = (process.env.OPENROUTER_BASE || 'https://openrouter.ai/api/v1').replace(/\/$/, '');
  const response = await fetch(`${base}/chat/completions`, { method: 'POST', headers: { Authorization: `Bearer ${process.env.OPENROUTER_API_KEY}`, 'Content-Type': 'application/json' }, body: JSON.stringify(payload), signal: AbortSignal.timeout(280_000) });
  const body = await response.json();
  if (!response.ok) throw new Error(`${response.status}: ${body?.error?.message || ''}`);
  const choice = body.choices?.[0];
  const { parseLooseJSON } = await import('../src/util.js');
  let result = null;
  try { result = parseLooseJSON(choice?.message?.content || ''); } catch { /* не JSON */ }
  // Как сервер: строки — по номеру позиции, цена источника — только если она названа и согласуется с вилкой.
  const rows = Array.isArray(result) ? result : result?.items;
  if (Array.isArray(rows)) {
    result = { items: estimate.alignRows(items, rows.filter((r) => r && r.name)).map((row, i) => (row && estimate.sanitize({ ...row, name: items[i].name, kind: items[i].kind }, { strict: Boolean(opt.strict) })) || {}) };
  }
  return { result, usd: Number(body.usage?.cost) || 0, seconds: (Date.now() - started) / 1000, finish: choice?.finish_reason, promptTokens: body.usage?.prompt_tokens,
    searches: body.usage?.server_tool_use_details?.web_search_requests ?? null };
}

// ---------- наборы ----------

const suites = {
  async audit(spec) {
    const fx = JSON.parse(readFix('audit-bathroom.json'));
    const schema = { type: 'object', properties: { verdict: { type: 'string' }, issues: { type: 'array', items: { type: 'object', properties: { severity: { type: 'string', enum: ['critical', 'warning', 'info'] }, text: { type: 'string' } }, required: ['severity', 'text'] } }, additions: { type: 'array', items: { type: 'object', properties: { section: { type: 'string' }, name: { type: 'string' }, unit: { type: 'string' }, quantity: { type: 'number' }, basis: { type: 'string' } }, required: ['section', 'name', 'unit', 'quantity', 'basis'] } } }, required: ['verdict', 'issues', 'additions'] };
    const call = await callJSON(spec, { system: fx.system, messages: [{ role: 'user', content: fx.message }], schema, name: 'audit', maxTokens: 6000, effort: 'medium' });
    return { ...call, grade: scoreAudit(call.result) };
  },
  async design(spec) {
    const plan = JSON.parse(readFix('design-plan.json'));
    const call = await callJSON(spec, { system: readFix('design-system.txt'), messages: [{ role: 'user', content: plan.request }], schema: JSON.parse(readFix('design-schema.json')), name: 'design_proposal', maxTokens: 12000, effort: 'medium' });
    return { ...call, grade: scoreDesign(call.result, plan) };
  },
  async count(spec) {
    const dir = opt.images;
    if (!dir) throw new Error('--images <папка>: фото с числом в имени, например rebar-47.jpg');
    const files = fs.readdirSync(dir).filter((f) => /\d+\.(jpe?g|png)$/i.test(f));
    const system = readFix('count-system.txt');
    const schema = { type: 'object', properties: { points: { type: 'array', items: { type: 'object', properties: { x: { type: 'number' }, y: { type: 'number' } }, required: ['x', 'y'] } }, kind: { type: 'string', enum: ['rebar', 'pipe', 'board', 'timber', 'other'] }, objectName: { type: 'string' }, note: { type: 'string' } }, required: ['kind', 'objectName', 'points', 'note'] };
    const out = [];
    for (const file of files) {
      const truth = Number(file.match(/(\d+)\.(jpe?g|png)$/i)[1]);
      const image = fs.readFileSync(path.join(dir, file)).toString('base64');
      const call = await callJSON(spec, { system, messages: [{ role: 'user', content: 'Посчитай торцы на фото и верни центр каждого.', image }], schema, name: 'count_result', maxTokens: 8000 });
      out.push({ ...call, file, grade: scoreCount(call.result, truth) });
    }
    return out;
  },
  async prices(spec) {
    const fx = JSON.parse(readFix('prices-krasnodar.json'));
    const size = Number(opt.batch || 5);
    const out = [];
    for (let i = 0; i < fx.items.length; i += size) {
      const items = fx.items.slice(i, i + size);
      const call = await callPrices(spec, { city: fx.city, items });
      out.push({ ...call, batch: `${i + 1}–${i + items.length}`, grade: { ...scorePrices(call.result, items, fx.local || []), searches: call.searches } });
    }
    return out;
  },
  async render(spec) {
    const dir = opt.images;
    if (!dir) throw new Error('--images <папка>: исходные кадры (jpg/png)');
    if (!spec.startsWith('or:')) throw new Error('рендер — только модели OpenRouter: or:<id>');
    const { withCost, newMeter } = await import('../src/util.js');
    const images = await import('../src/providers/images.js');
    const { config } = await import('../src/config.js');
    const model = spec.slice(3);
    const engine = { id: `openrouter:${model}`, vendor: 'openrouter', model, title: model };
    // Те же правила точности, что у /v1/ai/images без рецепта (precisePrompt).
    const prompt = images.precisePrompt(typeof opt.prompt === 'string' ? opt.prompt : readFix('render-prompt.txt').trim());
    const save = typeof opt.save === 'string' ? opt.save : path.join(process.cwd(), 'eval-renders');
    fs.mkdirSync(save, { recursive: true });
    const deny = config.openrouter.dataCollection === 'deny';
    const out = [];
    for (const file of fs.readdirSync(dir).filter((f) => /\.(jpe?g|png)$/i.test(f)).sort()) {
      const started = Date.now();
      const meter = newMeter();
      try {
        const image = fs.readFileSync(path.join(dir, file)).toString('base64');
        const b64 = await withCost(meter, () => images.render(engine, { image, prompt, aspectRatio: opt.aspect || '4:3', resolution: opt.resolution }));
        const name = `${path.parse(file).name}-${model.split('/').pop()}-${started}.${b64.startsWith('iVBOR') ? 'png' : 'jpg'}`;
        fs.writeFileSync(path.join(save, name), Buffer.from(b64, 'base64'));
        out.push({ usd: meter.total, seconds: (Date.now() - started) / 1000, file, saved: name, grade: { score: 1, deny } });
      } catch (error) {
        out.push({ file, error: `${file}: ${error.message}${deny ? ' (data_collection=deny)' : ''}` });
      }
    }
    return out;
  },
};

// ---------- самопроверка оценщиков ----------

function selftest() {
  const plan = JSON.parse(readFix('design-plan.json'));
  const good = { title: 't', summary: 's', floor: {}, walls: {}, ceiling: {}, palette: [], materials: [], budgetMin: 1, budgetMax: 2, renderPromptEnglish: 'x', items: [
    { name: 'Диван', kind: 'sofa', width: 2.4, depth: 0.95, height: 0.85, count: 1, placement: 'wall', wall: 4 },
    { name: 'ТВ-тумба', kind: 'storage', width: 2.4, depth: 0.4, height: 0.45, count: 1, placement: 'wall', wall: 2 },
    { name: 'Высокий шкаф', kind: 'storage', width: 0.8, depth: 0.45, height: 2.3, count: 2, placement: 'wall', wall: 2, target: 2 },
    { name: 'Стол', kind: 'desk', width: 1.2, depth: 0.6, height: 0.75, count: 1, placement: 'wall', wall: 1 },
    { name: 'Стеллаж для игрушек', kind: 'storage', width: 1.5, depth: 0.4, height: 0.8, count: 1, placement: 'wall', wall: 1 },
    { name: 'Растение', kind: 'plant', width: 0.4, depth: 0.4, height: 1.3, count: 1, placement: 'corner', wall: 3 },
  ] };
  // Ошибка Sonnet из ручного теста 11.12: стол 1,2 м у стены с окном и радиатором (свободно по 1,0 м).
  const bad = { ...good, items: [...good.items.slice(0, 3), { name: 'Стол у окна', kind: 'desk', width: 1.2, depth: 0.6, height: 0.75, count: 1, placement: 'wall', wall: 3 }, { name: 'Унитаз', kind: 'toilet', width: 0.4, depth: 0.55, height: 0.4, count: 1, placement: 'wall', wall: 2 }] };
  const checks = [];
  const expect = (name, cond) => { checks.push([name, cond]); };
  expect('дизайн без нарушений', scoreDesign(good, plan).problems.length === 0);
  const badProblems = scoreDesign(bad, plan).problems.join(' | ');
  expect('стол у окна с радиатором пойман', /Стол у окна.*не помещается на стене 3/.test(badProblems));
  expect('унитаз в гостиной пойман', /Унитаз: запрещено/.test(badProblems));
  const audit = scoreAudit({ issues: [{ text: 'Стяжка посчитана в м³, а объём 4,5 — это м²' }, { text: 'Цена укладки 25 000 ₽/м² завышена в 15 раз' }, { text: 'Позиции 5 и 6 — двойной счёт одной плитки' }], additions: [{ name: 'Гидроизоляция пола и стен' }] });
  expect('аудит: 4/5 и пропущен вывоз мусора', audit.hits === '4/5' && audit.missed[0] === 'нет вывоза мусора');
  expect('счёт: 45 из 50 → 0,9', Math.abs(scoreCount({ points: Array(45).fill({ x: 1, y: 1 }) }, 50).score - 0.9) < 1e-9);
  const refs = JSON.parse(readFix('prices-krasnodar.json')).items.slice(0, 2);
  const prices = scorePrices({ items: [{ typical: refs[0].low, sources: [{ url: 'https://x.ru' }] }, { typical: refs[1].high * 2, sources: [] }] }, refs);
  expect('цены: 1 из 2 в вилке, 1 со ссылкой', prices.inRange === '1/2' && prices.withLinks === '1/2');
  const city = scorePrices({ items: [{ typical: refs[0].low, sources: [{ url: 'https://krasnodar.example.ru/p/1' }] }, { typical: refs[1].low, sources: [{ url: 'https://shop.example.ru/' }] }] }, refs, ['krasnodar']);
  expect('цены: ссылка на страницу города — 1 из 2', city.cityLinks === '1/2');
  let failed = 0;
  for (const [name, ok] of checks) { console.log(`${ok ? 'ок  ' : 'FAIL'} ${name}`); if (!ok) failed += 1; }
  if (failed) { console.log(badProblems); process.exit(1); }
}

// ---------- запуск ----------

if (opt.selftest) { selftest(); process.exit(0); }
const suite = suites[opt.suite];
if (!suite) { console.error(`--suite: ${Object.keys(suites).join(' | ')}`); process.exit(1); }
const models = String(opt.models || '').split(',').map((s) => s.trim()).filter(Boolean);
if (!models.length) { console.error('--models or:<id>,gigachat,yandex'); process.exit(1); }
const runs = Math.max(1, Number(opt.runs || 1));
const report = [];
for (const spec of models) {
  const rows = [];
  for (let r = 0; r < runs; r += 1) {
    try {
      const got = await suite(spec);
      rows.push(...(Array.isArray(got) ? got : [got]));
    } catch (error) { rows.push({ error: error.message }); }
  }
  // Ответ запасной модели (сработал fallback OpenRouter) этой модели не засчитываем — ни в цену, ни в оценку.
  const ok = rows.filter((r) => !r.error && !r.answered);
  const usd = ok.map((r) => r.usd).filter((v) => v != null);
  const rub = ok.map((r) => r.rub).filter((v) => v != null);
  const line = {
    model: spec, calls: rows.length, errors: rows.filter((r) => r.error).length,
    usdMedian: round(median(usd)), usdMax: round(Math.max(...usd)), rubMedian: rub.length ? round(median(rub), 2) : null,
    secondsMedian: round(median(ok.map((r) => r.seconds)), 1), secondsMax: round(Math.max(...ok.map((r) => r.seconds)), 1),
    scoreMedian: round(median(ok.map((r) => r.grade?.score ?? 0)), 2),
    otherModelAnswered: rows.filter((r) => r.answered).map((r) => r.answered),
    notes: ok.map((r) => r.grade).slice(0, 3),
    failures: rows.filter((r) => r.error).map((r) => r.error).slice(0, 3),
  };
  report.push({ ...line, rows: opt.verbose ? rows : undefined });
  console.log(`${spec}: оценка ${line.scoreMedian} | $${line.usdMedian ?? '—'} (макс ${line.usdMax ?? '—'})${line.rubMedian != null ? ` | ≈${line.rubMedian} ₽` : ''} | ${line.secondsMedian} с (макс ${line.secondsMax}) | ошибок ${line.errors}/${line.calls}${line.otherModelAnswered.length ? ` | ответила другая модель: ${line.otherModelAnswered.length} (не засчитано)` : ''}`);
  for (const note of line.notes) console.log('   ', JSON.stringify(note));
  for (const failure of line.failures) console.log('   ошибка:', failure);
}
if (opt.out) fs.writeFileSync(opt.out, JSON.stringify({ suite: opt.suite, at: new Date().toISOString(), runs, report }, null, 2));
