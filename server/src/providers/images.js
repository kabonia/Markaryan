// Pictures: the photoreal version of the exact 3D render (edit by a reference image) and pictures by description.
// Engines come in IMAGE_ENGINES order: OpenRouter image models (Nano Banana Pro, GPT Image, FLUX…) with one key,
// and OpenAI or Black Forest Labs directly. Every address is configurable, so calls can go through a proxy abroad.
// Engine ids look like "openrouter:google/gemini-3-pro-image", "openai:gpt-image-2.6-sunburst", "bfl:flux-3-image".
import { config } from '../config.js';
import { ApiError, request, readJSON, sleep, addCost, addWaste, budgetLeft } from '../util.js';
import { isRealPhotoPrompt, photoEditPrompt } from '../photo-edit.js';
import { frameUsd } from '../pricing.js';

const TITLES = {
  'gemini-3-pro-image': 'Nano Banana Pro',
  'gemini-nano-banana-3': 'Nano Banana 3',
  'gemini-nano-banana-2.1': 'Nano Banana 2.1',
  'gemini-3.1-flash-image': 'Nano Banana 2',
  'gpt-image-2.6-sunburst': 'GPT Image 2.6 Sunburst',
  'gpt-image-2.6-flare': 'GPT Image 2.6 Flare',
  'gpt-image-2.5-sunburst': 'GPT Image 2.5 Sunburst',
  'gpt-image-2': 'GPT Image 2',
  'flux-3-1-image': 'FLUX 3.1',
  'flux-3-image': 'FLUX 3',
  'flux-kontext-max': 'FLUX Kontext Max',
  'flux-kontext-pro': 'FLUX Kontext Pro',
  'seedream-5-0-pro': 'Seedream 5.0 Pro',
  'seedream-5-5': 'Seedream 5.5',
};
const title = (model) => TITLES[model.split('/').pop()] || model.split('/').pop();

/** Engines that have keys, in the configured order. */
export function imageEngines() {
  const list = [];
  for (const vendor of config.images.order) {
    if (vendor === 'openrouter' && config.openrouter.apiKey) {
      for (const model of config.openrouter.imageModels) list.push({ id: `openrouter:${model}`, vendor, model, title: title(model) });
    }
    if (vendor === 'openai' && config.openai.apiKey) list.push({ id: `openai:${config.openai.imageModel}`, vendor, model: config.openai.imageModel, title: title(config.openai.imageModel) });
    if (vendor === 'bfl' && config.bfl.apiKey) list.push({ id: `bfl:${config.bfl.model}`, vendor, model: config.bfl.model, title: title(config.bfl.model) });
  }
  return list;
}

// MARK: Точность рендера — как в «прогулке по рендеру»: геометрия основы сохраняется до пикселя.
// Основа — точный 3D‑рендер (комната, дом, скан) или фото объекта. ИИ меняет только материалы, свет и то, о чём прямо просили;
// стены, углы, окна, двери, проёмы и предметы остаются на своих местах, прямые — прямыми, ничего не дорисовывается.
// Без бликов: ни белых пятен на потолке и стекле, ни пересвета, ни дымки (жалоба владельца на «блики» в рендерах).
export const ANTI_GLARE_RULE = ' No glare, no bright white blobs, no blown-out highlights, no lens flare, no bloom, no haze; glass is clear and almost invisible, matte surfaces stay matte.';
export const EXACT_RULES = ' PRECISION RULES (most important): the input is an exact technical 3D render. Keep the camera, lens, perspective and framing exactly;'
  + ' every wall edge, corner, ceiling and floor line, window, door, opening and every object must stay at exactly the same pixel position with the same outline and size;'
  + ' straight lines stay perfectly straight (no fisheye, no warping, no bending); do not add, remove, move, resize or reshape anything —'
  + ' no extra furniture, plants, lamps, pictures, rugs or decor that are not in the input; only make the existing surfaces, materials and light photorealistic.'
  + ANTI_GLARE_RULE
  + ' No people, no text, no watermark.';
export const PHOTO_RULES = ' PRECISION RULES (most important): keep the camera, lens, perspective and framing exactly as in the input image;'
  + ' walls, corners, ceiling and floor lines, windows, doors, openings, radiators and built-in elements stay at exactly the same pixel positions and sizes;'
  + ' straight lines stay perfectly straight (no fisheye, no warping, no bending); change only what the instructions ask (finishes, materials, furniture, decor).'
  + ANTI_GLARE_RULE
  + ' No people, no text, no watermark.';
/**
 * Старые версии приложения (Живой рендер 360° v1) шлют развёртку 360°: в ней прямые по правилам проекции изогнуты,
 * поэтому правило «прямые остаются прямыми» ей вредит (модель «выпрямляла» панораму в обычное фото и рисовала лишние окна).
 */
export const PANORAMA_RULES = ' This is a full 360° equirectangular panorama: keep exactly the equirectangular projection of image 1, lines curve exactly as in image 1;'
  + ' do not convert it to a normal perspective photo; no extra windows; ceiling stays flat.';
const PANORAMA = /equirectangular|360\s*°\s*panorama|360-degree panorama/i;
/**
 * Инструкция к правке картинки + правила точности по типу основы (3D‑рендер, фото или развёртка 360° старых версий);
 * точечная правка «в кружке» — как есть. Новые версии присылают рецепт — тогда правила собирает render-rules.js.
 */
export function precisePrompt(prompt) {
  let p = photoEditPrompt(prompt) ?? String(prompt || '');
  if (!p || isRealPhotoPrompt(p) || /red circle|magenta|PRECISION RULES/i.test(p)) return p;
  const exact = /3D (render|scan|model)|this exact house|right after renovation/i.test(p);
  if (exact) p = p.replace(/,?\s*tasteful decor \([^)]*\)/gi, '');
  if (PANORAMA.test(p)) return p + PANORAMA_RULES + ANTI_GLARE_RULE;
  return p + (exact ? EXACT_RULES : PHOTO_RULES);
}

/**
 * Модель принимает seed: IMAGE_SEED_MODELS (части названий), иначе встроенный список — по каталогу OpenRouter
 * (/images/models, сверено 14.12.2026). Gemini, GPT Image, FLUX 3 / 3.1 и Seedream 5.5 / 5.0 Flash зерно не принимают.
 */
export const SEED_MODEL = /(seedream-(4\.5|5-0-pro|5-0-lite)|qwen-image|flux\.2-|flux-3-image-klein|krea)/i;
export function seedCapable(model) {
  const name = String(model || '').toLowerCase();
  const list = config.images.seedModels || [];
  return list.length ? list.some((part) => name.includes(part)) : SEED_MODEL.test(name);
}
const validSeed = (seed) => Number.isInteger(seed) && seed >= 0 && seed <= 2_147_483_647;

/**
 * Какие из разрешений 1K / 2K / 4K модель умеет (каталог OpenRouter, сверено 14.12.2026); модель не из списка — все три.
 * Неподдержанное разрешение провайдер отклоняет (400): кадр зря уходил бы к запасному движку, который дороже.
 */
const RESOLUTION_LIMITS = [
  [/seedream-5-0-lite/i, ['2K', '4K']],
  [/seedream-5-(0-pro|0-flash|5)/i, ['1K', '2K']],
  [/qwen-image|grok-imagine|krea\/k3/i, ['1K', '2K']],
];
const TIERS = ['1K', '2K', '4K'];
/** Разрешение, которое уйдёт модели: запрошенное, если она его умеет, иначе ближайшее меньшее (нет меньших — наименьшее своё). */
export function modelResolution(model, wanted) {
  const tier = TIERS.includes(wanted) ? wanted : '2K';
  const allowed = RESOLUTION_LIMITS.find(([pattern]) => pattern.test(String(model || '')))?.[1];
  if (!allowed || allowed.includes(tier)) return tier;
  const lower = TIERS.slice(0, TIERS.indexOf(tier)).reverse().find((t) => allowed.includes(t));
  return lower || allowed[0];
}

const isFlux = (engine) => /flux/i.test(engine.model);
const isGPT = (engine) => /gpt-image/i.test(engine.model);

/** A render model the app may choose (OPENROUTER_RENDER_CHOICES) even when the server's own list leaves it out. */
function choiceEngine(id) {
  if (!config.openrouter.apiKey || typeof id !== 'string') return null;
  const model = id.startsWith('openrouter:') ? id.slice('openrouter:'.length) : id;
  return config.openrouter.renderChoices.includes(model) ? { id: `openrouter:${model}`, vendor: 'openrouter', model, title: title(model) } : null;
}

/** Render models the app can offer on the «Дизайн» step, with their titles. */
export function renderChoices() {
  return config.openrouter.apiKey ? config.openrouter.renderChoices.map((model) => ({ id: `openrouter:${model}`, title: title(model) })) : [];
}

/** "auto" — every engine in order; an engine id — only that one; "flux" / "gpt" — what app versions up to 1.2 ask for. */
export function resolveEngines(requested) {
  const all = imageEngines();
  if (!requested || requested === 'auto') return all;
  if (requested === 'flux') return all.filter(isFlux);
  if (requested === 'gpt') return all.filter(isGPT);
  const exact = all.filter((engine) => engine.id === requested);
  const choice = exact.length ? null : choiceEngine(requested);
  return choice ? [choice] : exact;
}

/** The engine the user picked first, then the server's engines in order as fallbacks; an unknown pick is ignored. */
export function preferredEngines(prefer) {
  const all = imageEngines();
  if (typeof prefer !== 'string' || !prefer) return all;
  const chosen = all.find((engine) => engine.id === prefer || engine.model === prefer) || choiceEngine(prefer);
  return chosen ? [chosen, ...all.filter((engine) => engine.id !== chosen.id)] : all;
}

/** Capability names app versions up to 1.2 understand. */
export const legacyEditEngines = () => {
  const all = imageEngines();
  return [all.some(isFlux) ? 'flux' : null, all.some(isGPT) ? 'gpt' : null].filter(Boolean);
};

function failure(name, status, body) {
  const message = body?.error?.message || (typeof body?.detail === 'string' ? body.detail : '') || body?.message || '';
  if (status === 401 || status === 403) return new ApiError(502, `${name}: ключ не подошёл или нет доступа${message ? ` (${message})` : ''}.`);
  if (status === 402) return new ApiError(502, `${name}: закончились кредиты.`);
  if (status === 429) return new ApiError(429, `${name} занят. Попробуйте через минуту.`, { retryable: true });
  if (status >= 500 || status === 408) return new ApiError(502, `${name} временно недоступен (${status}).`, { retryable: true });
  return new ApiError(502, `${name}: ${message || `ошибка ${status}`}`);
}

async function download(url, name, signal) {
  const file = await request(url, { signal }, 60_000);
  if (!file.ok) throw new ApiError(502, `${name}: не удалось скачать картинку.`, { retryable: true });
  return Buffer.from(await file.arrayBuffer()).toString('base64');
}

// MARK: OpenRouter Image API (https://openrouter.ai/docs/guides/overview/multimodal/image-generation)

/** Прайс кадра, $ (OpenRouter, 2K), — если ответ не содержит стоимости. */
const IMAGE_PRICE_USD = {
  'google/gemini-3-pro-image': 0.134, 'google/gemini-nano-banana-2.1': 0.04, 'google/gemini-3.1-flash-image': 0.039,
  'google/gemini-nano-banana-3': 0.064,
  'openai/gpt-image-2.6-sunburst': 0.17, 'bytedance-seed/seedream-5-0-pro': 0.1,
  // FLUX 3 — $0,10 за кадр 2K (прайс OpenRouter на 14.12.2026; было 0,06), FLUX 3.1 в режиме quality — $0,03.
  'black-forest-labs/flux-3-image': 0.1, 'black-forest-labs/flux-3-1-image': 0.03,
};

/** Оценка цены одного кадра движка ($) в этом разрешении (4K дороже): замеры pricing.FRAME_USD, иначе прайс 2K. */
export function engineCost(engine, resolution) {
  if (resolution) return frameUsd(engine.vendor === 'openai' ? `openai/${engine.model}` : engine.vendor === 'bfl' ? `black-forest-labs/${engine.model}` : engine.model, resolution);
  if (engine.vendor === 'openrouter') return IMAGE_PRICE_USD[engine.model] ?? 0.15;
  if (engine.vendor === 'openai') return IMAGE_PRICE_USD[`openai/${engine.model}`] ?? 0.2;
  return IMAGE_PRICE_USD[`black-forest-labs/${engine.model}`] ?? 0.1;
}

async function openrouterImage(model, { image, prompt, aspectRatio, references = [], resolution, seed }, signal) {
  const vendor = model.split('/')[0];
  const body = { model, prompt: String(prompt).slice(0, 30_000), n: 1, aspect_ratio: aspectRatio };
  if (vendor === 'openai') {
    body.quality = 'high';
    // JPEG вместо PNG по умолчанию: ответ в 4–6 раз меньше — кадр быстрее доходит до iPhone по мобильной сети
    // (прямой вызов OpenAI ниже просит то же). 95 — на глаз без потерь.
    body.output_format = 'jpeg';
    body.output_compression = 95;
  } else if (['google', 'black-forest-labs', 'bytedance-seed'].includes(vendor)) {
    // Только то разрешение, которое модель умеет (Seedream 5.0 Pro — до 2K): иначе провайдер отклонит запрос.
    body.resolution = modelResolution(model, resolution || config.images.resolution);
  }
  // FLUX 3.1: режим quality (а не fast) — явно, чтобы не зависеть от значения по умолчанию.
  if (/flux-3-1-image/i.test(model)) body.quality = 'high';
  // Один seed на весь дом — одинаковый «почерк» кадров; только моделям, которые его принимают (иначе 400 у провайдера).
  if (seed !== undefined && validSeed(seed) && seedCapable(model)) body.seed = seed;
  // The photo to edit first, then the client's own materials and products (tile, facade, toilet…) as extra references.
  const inputs = [image, ...references].filter(Boolean);
  if (inputs.length) body.input_references = inputs.map((b64) => ({ type: 'image_url', image_url: { url: `data:image/jpeg;base64,${b64}` } }));
  if (config.openrouter.dataCollection === 'deny') body.provider = { data_collection: 'deny' };
  const response = await request(`${config.openrouter.base}/images`, {
    method: 'POST', headers: { Authorization: `Bearer ${config.openrouter.apiKey}`, 'Content-Type': 'application/json' }, body: JSON.stringify(body), signal,
  }, 300_000);
  const result = await readJSON(response);
  if (!response.ok) throw failure(title(model), response.status, result);
  // Стоимость кадра: точная из ответа, если OpenRouter её прислал, иначе — по прайсу модели (пометка «оценка»).
  if (Number.isFinite(Number(result?.usage?.cost))) addCost(result.usage);
  else addCost({ cost: IMAGE_PRICE_USD[model] ?? 0.15 }, { estimated: true });
  const first = result?.data?.[0];
  if (first?.b64_json) return first.b64_json;
  if (first?.url) return download(first.url, title(model), signal);
  throw new ApiError(502, `${title(model)} не вернул картинку.`, { retryable: true });
}

// MARK: OpenAI Images API (edits with the reference, generations without it; seed не принимает — не отправляется)

async function openaiImage(model, { image, prompt, size, references = [] }, signal) {
  const name = title(model);
  const headers = { Authorization: `Bearer ${config.openai.apiKey}` };
  let response;
  if (image) {
    const form = new FormData();
    form.append('model', model);
    form.append('prompt', String(prompt).slice(0, 30_000));
    form.append('size', size || '1536x1152');
    form.append('quality', 'high');
    form.append('output_format', 'jpeg');
    form.append('n', '1');
    form.append('image[]', new Blob([Buffer.from(image, 'base64')], { type: 'image/jpeg' }), 'render.jpg');
    references.forEach((ref, i) => form.append('image[]', new Blob([Buffer.from(ref, 'base64')], { type: 'image/jpeg' }), `material-${i + 1}.jpg`));
    response = await request(`${config.openai.base}/images/edits`, { method: 'POST', headers, body: form, signal }, 300_000);
  } else {
    response = await request(`${config.openai.base}/images/generations`, {
      method: 'POST', headers: { ...headers, 'Content-Type': 'application/json' },
      body: JSON.stringify({ model, prompt: String(prompt).slice(0, 30_000), size: size || '1536x1024', quality: 'high', output_format: 'jpeg', n: 1 }), signal,
    }, 300_000);
  }
  const result = await readJSON(response);
  if (!response.ok) throw failure(name, response.status, result);
  const b64 = result?.data?.[0]?.b64_json;
  if (!b64) throw new ApiError(502, `${name} не вернул картинку.`, { retryable: true });
  return b64;
}

// MARK: Black Forest Labs (FLUX 3 Image; FLUX.1 Kontext for older keys)

async function bflImage(model, { image, prompt, aspectRatio, references = [], seed }, signal) {
  const name = title(model);
  const body = /kontext/i.test(model)
    ? { prompt: String(prompt).slice(0, 2500), ...(image ? { input_image: image } : {}), output_format: 'jpeg', safety_tolerance: 2, prompt_upsampling: false }
    : { prompt: String(prompt).slice(0, 10_000), ...(image ? { images: [image, ...references], resolution: 'match_input' } : { aspect_ratio: aspectRatio, resolution: config.images.resolution.toLowerCase() }), safety_tolerance: 2, grounding: false };
  // BFL принимает seed у всех своих моделей.
  if (seed !== undefined && validSeed(seed)) body.seed = seed;
  const start = await request(`${config.bfl.base}/${model}`, {
    method: 'POST', headers: { 'x-key': config.bfl.apiKey, 'Content-Type': 'application/json', accept: 'application/json' }, body: JSON.stringify(body), signal,
  }, 60_000);
  const created = await readJSON(start);
  if (!start.ok || !created.polling_url) throw failure(name, start.status, created);
  const deadline = Date.now() + 240_000;
  while (Date.now() < deadline) {
    await sleep(config.bfl.pollMs);
    if (signal?.aborted) throw Object.assign(new ApiError(499, `${name}: остановлен.`), { aborted: true });
    const poll = await request(created.polling_url, { headers: { 'x-key': config.bfl.apiKey, accept: 'application/json' }, signal }, 30_000);
    const state = await readJSON(poll);
    if (!poll.ok) throw failure(name, poll.status, state);
    if (state.status === 'Ready') {
      const sample = state.result?.sample;
      if (!sample) throw new ApiError(502, `${name} не вернул картинку.`, { retryable: true });
      return download(sample, name, signal); // signed link, valid for minutes: download right away
    }
    if (['Request Moderated', 'Content Moderated'].includes(state.status)) throw new ApiError(422, `${name} отклонил запрос модерацией.`);
    if (['Error', 'Failed', 'Task not found'].includes(state.status)) throw new ApiError(502, `${name} не смог создать изображение (${state.status}).`, { retryable: true });
  }
  throw new ApiError(504, `${name} не успел за 4 минуты.`, { retryable: true });
}

/** One engine: edit when `image` (base64 JPEG) is given, otherwise a picture by description. Returns base64.
 *  `signal` — отмена (кадр уже готов у другого движка или вышел общий срок). */
export function render(engine, params, signal) {
  if (engine.vendor === 'openrouter') return openrouterImage(engine.model, params, signal);
  // Прямые OpenAI и BFL цену не сообщают: в счётчик — оценка кадра (иначе расход виден как 0 $).
  const direct = engine.vendor === 'openai' ? openaiImage(engine.model, params, signal) : bflImage(engine.model, params, signal);
  return direct.then((image) => { addCost({ cost: costOf(engine, params) }, { estimated: true }); return image; });
}

// MARK: Здоровье движков: кто сейчас падает или тормозит — в конец очереди (быстрый движок первым, качество — по порядку)

const health = new Map(); // engine.id → { fails, until, ms }

/** Состояние движков (для журнала и проверок). */
export function engineHealth() { return Object.fromEntries(health); }
export function resetEngineHealth() { health.clear(); }

function noteSuccess(engine, ms) {
  const was = health.get(engine.id);
  health.set(engine.id, { fails: 0, until: 0, ms: was?.ms ? Math.round(was.ms * 0.6 + ms * 0.4) : ms });
}
function noteFailure(engine, error, { slow = false } = {}) {
  // Отказ по смыслу запроса (модерация, формат, ключ) — движок здоров; сбой, перегрузка, молчание — нет.
  if (!slow && !error?.retryable) return;
  const was = health.get(engine.id) || { fails: 0, until: 0, ms: 0 };
  const fails = was.fails + 1;
  health.set(engine.id, { ...was, fails, until: fails >= 2 || slow ? Date.now() + config.images.cooldownMs : was.until });
}

/**
 * Порядок на этот кадр: сначала движки в порядке настройки (лучшее качество первым), но без тех, кто сейчас
 * в «остывании» (подряд падал) или в среднем рисует дольше порога подстраховки, — те в конце, в том же порядке.
 */
export function orderedEngines(engines, hedgeMs = config.images.hedgeMs, now = Date.now()) {
  const ready = [], slow = [], cooling = [];
  for (const engine of engines) {
    const h = health.get(engine.id);
    if (h && h.until > now) cooling.push(engine);
    else if (h && h.ms > hedgeMs) slow.push(engine);
    else ready.push(engine);
  }
  return [...ready, ...slow, ...cooling];
}

const costOf = (engine, params) => engineCost(engine, params.resolution || (engine.vendor === 'openai' ? undefined : config.images.resolution));

/**
 * Кадр любым движком, быстро и без вечного ожидания:
 * — движки по очереди (`orderedEngines`); ошибка — сразу следующий;
 * — первый молчит дольше `hedgeMs` — параллельно запускается следующий (если оба кадра помещаются в бюджет вызова),
 *   берётся первый готовый, остальные отменяются;
 * — общий срок `deadlineMs`: дольше — ошибка 504 «Повторить» (кредиты вернутся, готовое по ключу задачи не теряется).
 * `onStage({ engine, hedged })` — какой движок сейчас рисует (для журнала и статуса).
 */
export async function renderWithFallback(engines, params, { deadlineMs = config.images.deadlineMs, hedgeMs, onStage } = {}) {
  const hedge = hedgeMs ?? (params.resolution === '4K' ? config.images.hedgeMs4K : config.images.hedgeMs);
  const queue = orderedEngines(engines, hedge);
  const started = Date.now();
  const running = new Map();
  let last;
  let reserved = 0;
  return new Promise((resolve, reject) => {
    let done = false;
    let hedgeTimer = null;
    const stop = (settle) => {
      if (done) return;
      done = true;
      clearTimeout(hedgeTimer);
      clearTimeout(deadlineTimer);
      for (const run of running.values()) run.controller.abort();
      running.clear();
      settle();
    };
    const fail = () => stop(() => reject(last ?? new ApiError(400, 'Этот генератор не подключён на сервере.')));
    // Следующий движок из очереди; false — запускать больше нечего (или не помещается в бюджет).
    const launch = () => {
      while (queue.length > 0 && !done) {
        const engine = queue.shift();
        const cost = costOf(engine, params);
        // Кадр этого движка не помещается в остаток бюджета вызова (с учётом уже рисующих) — следующий, но не сверх цены.
        if (cost + reserved > budgetLeft()) {
          if (running.size === 0) last = Object.assign(new ApiError(413, 'Этот кадр получился бы дороже своей цены — попробуйте ещё раз чуть позже.'), { budget: true });
          continue;
        }
        reserved += cost;
        const controller = new AbortController();
        const run = { engine, controller, cost, at: Date.now() };
        running.set(engine.id, run);
        onStage?.({ engine, hedged: running.size > 1 });
        render(engine, params, controller.signal).then((image) => {
          if (done) return;
          noteSuccess(engine, Date.now() - run.at);
          running.delete(engine.id);
          for (const other of running.values()) {
            console.warn(`[images] ${other.engine.id} cancelled: ${engine.id} was faster`);
            // Прерванный кадр подстраховки провайдер, скорее всего, уже посчитал: это расход сервера, не человека.
            addWaste(other.cost);
          }
          stop(() => resolve({ image, engine }));
        }, (error) => {
          running.delete(engine.id);
          reserved -= cost;
          if (done || error?.aborted) return;
          last = error;
          noteFailure(engine, error);
          console.warn(`[images] ${engine.id} failed: ${error.message}`);
          // Никто больше не рисует — сразу следующий движок; рисует подстраховка — ждём её (таймер подстраховки идёт).
          if (running.size === 0 && !launch()) fail();
        });
        armHedge();
        return true;
      }
      return false;
    };
    // Подстраховка: самый свежий из рисующих молчит дольше порога — запускаем следующий движок параллельно.
    function armHedge() {
      clearTimeout(hedgeTimer);
      if (queue.length === 0) return;
      hedgeTimer = setTimeout(() => {
        if (done) return;
        for (const run of running.values()) if (Date.now() - run.at >= hedge) noteFailure(run.engine, null, { slow: true });
        launch();
      }, hedge);
      hedgeTimer.unref?.();
    }
    const deadlineTimer = setTimeout(() => {
      for (const run of running.values()) noteFailure(run.engine, null, { slow: true });
      const minutes = Math.max(1, Math.round(deadlineMs / 60_000));
      last = new ApiError(504, `ИИ рисовал дольше ${minutes} мин — остановили. Нажмите ещё раз: готовые кадры сохранены.`, { retryable: true });
      console.warn(`[images] deadline ${Date.now() - started} ms: ${[...running.keys()].join(', ') || 'nothing running'}`);
      fail();
    }, deadlineMs);
    deadlineTimer.unref?.();
    if (!launch()) fail();
  });
}
