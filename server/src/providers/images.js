// Pictures: the photoreal version of the exact 3D render (edit by a reference image) and pictures by description.
// Engines come in IMAGE_ENGINES order: OpenRouter image models (Nano Banana 3, Nano Banana Pro, FLUX…) with one key,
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
const routed = (model) => ({ id: `openrouter:${model}`, vendor: 'openrouter', model, title: title(model) });

/** Engines that have keys, in the configured order. `models` — модели OpenRouter: для 3D‑кадра или для снимка. */
export function imageEngines(models = config.openrouter.imageModels) {
  const list = [];
  for (const vendor of config.images.order) {
    if (vendor === 'openrouter' && config.openrouter.apiKey) list.push(...models.map(routed));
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
/** Галочки «Что оставить?» в просьбе приложения. */
const KEPT = /(?:^|\. )Keep exactly as in the photo: ([^\n]*)$/;
/**
 * «Дизайн по фото», новый дизайн комнаты: инструкция сборок до 304 → та, с которой дверь, окно и трубы остаются на местах.
 * Фасад и «Доработать текущий» — null: ими занят photo-edit.js.
 */
export function redesignPrompt(prompt) {
  const text = String(prompt || '');
  const head = text.match(/^Redesign THIS (.+?) from the photo as a finished, professionally designed interior(?: in ([\s\S]+?))?\. Keep exactly: the camera position/);
  if (!head || /facade/i.test(head[1])) return null;
  const wish = text.match(/ Requested: ([\s\S]+?)\. Do not change the room's geometry:/)?.[1];
  const goods = text.match(/\n\nCLIENT'S OWN MATERIALS[\s\S]*$/)?.[0] || '';
  // Галочек в просьбе нет — старая сборка: окна, двери и трубы остаются.
  const kept = wish?.match(KEPT)?.[1];
  const keeps = (words, usual) => (kept === undefined ? usual : kept.includes(words));
  const openings = keeps('windows and doors', true), pipes = keeps('pipes, risers', true), floor = keeps('floor covering', false), ceiling = keeps('the ceiling', false);
  const surfaces = ['walls', ...(floor ? [] : ['floor']), ...(ceiling ? [] : ['ceiling'])];
  const listed = surfaces.length > 1 ? `${surfaces.slice(0, -1).join(', ')} and ${surfaces.at(-1)}` : surfaces[0];
  const fixed = [
    'every wall, corner, ceiling and floor line',
    openings ? 'every window with its frame, sashes, sill and the view outside; every door leaf with its opening' : 'every window opening with the view outside and every door opening (new frames, sills and door leaves are allowed)',
    ...(pipes ? ['every radiator, riser, gas and water pipe, valve and ventilation grille', 'every socket and switch'] : ['every radiator and ventilation grille']),
    ...(floor ? ['the floor covering with its material, colour and pattern'] : []),
    ...(ceiling ? ['the ceiling with its finish and lights'] : []),
  ].join('; ');
  return [
    `Image 1 is a phone photo of a real room. Show the same room after a finished renovation, used as a ${head[1]}: one real photograph taken from exactly the same camera position, direction, lens and framing.`,
    `FIXED, copied from image 1 at exactly the same pixel position, size and shape: ${fixed}. Their number does not change: none removed, none added.`
      + ' Every door and window of image 1 stays clearly visible: a wall with a door never becomes a plain wall, and no wardrobe, wall panel, picture, curtain or furniture covers a door, a window or a radiator or narrows the wall next to it.',
    `NEW: finishes of the ${listed}${ceiling ? '' : ', ceiling lights'}, furniture, textiles and decor; old furniture, worn finishes, loose wires and clutter are gone.`
      + `${head[2] ? ` Style: ${head[2]}.` : ''} Furniture stands at true scale and leaves a clear way to the door.`,
    ...(wish ? [`Requested: ${wish}.`] : []),
    'A PHOTOGRAPH, not a 3D visualisation: soft natural daylight from the existing window is the main light, lamps are only a gentle accent; neutral white balance, balanced exposure, natural contrast; real materials at true scale (wood grain, fabric weave, matte paint, thin grout lines), small natural imperfections, soft contact shadows, sharp. Straight lines stay straight, vertical lines stay vertical; no crop or zoom.'
      + ' No glare, no bright white blobs, no blown-out highlights, no lens flare, no bloom, no haze. No people, no text, no watermark.',
  ].join('\n\n') + goods;
}
/**
 * Инструкция к правке картинки + правила точности по типу основы (3D‑рендер, фото или развёртка 360° старых версий);
 * точечная правка «в кружке» и инструкция со своими правилами — как есть. С рецептом правила собирает render-rules.js.
 */
export function precisePrompt(prompt) {
  let p = photoEditPrompt(prompt) ?? redesignPrompt(prompt) ?? String(prompt || '');
  if (!p || isRealPhotoPrompt(p) || /red circle|magenta|PRECISION RULES|FIXED, copied from image 1/i.test(p)) return p;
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
  return config.openrouter.renderChoices.includes(model) ? routed(model) : null;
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

/** Движки, которые закрепляются за домом. Прежние сборки закрепляют любой ответивший, в том числе случайный запасной. */
const PINNED = /^google\/gemini-(nano-banana-3|3-pro-image)$/;

/**
 * Кто рисует кадр и в каком порядке. `prefer` — движок, выбранный в приложении: первым, незнакомый пропускается.
 * Повтор первого движка в списке — ещё один такой же запрос: он точнее и дешевле запасного. `requested` — один названный
 * движок; у кадра по рецепту (`recipe`) это движок, закреплённый за домом: дважды он, потом остальные (`after` — через
 * сколько сроков подстраховки).
 */
export function frameEngines({ requested = 'auto', prefer, recipe = false, photo = false } = {}) {
  const asked = requested === 'auto' ? [] : resolveEngines(requested);
  if (requested !== 'auto' && !recipe) return asked;
  const named = asked.filter((engine) => PINNED.test(engine.model));
  const all = imageEngines(photo ? config.openrouter.photoImageModels : undefined);
  const chain = all.length ? [all[0], ...all] : [];
  if (named.length) {
    const [next, ...rest] = chain.filter((engine) => engine.id !== named[0].id);
    return [named[0], named[0], ...(next ? [{ ...next, after: 2 }, ...rest] : [])];
  }
  const chosen = chain.find((engine) => engine.id === prefer || engine.model === prefer) || choiceEngine(prefer);
  if (!chosen) return chain;
  const at = chain.findIndex((engine) => engine.id === chosen.id);
  return [chosen, ...chain.filter((_, i) => i !== at)];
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
  // FLUX 3 — $0,10 за кадр 2K (прайс OpenRouter на 14.12.2026; было 0,06), FLUX 3.1 в качестве high — $0,045.
  'black-forest-labs/flux-3-image': 0.1, 'black-forest-labs/flux-3-1-image': 0.045,
};

/** Оценка цены одного кадра движка ($) в этом разрешении (4K дороже): замеры pricing.FRAME_USD, иначе прайс 2K. */
export function engineCost(engine, resolution) {
  if (resolution) return frameUsd(engine.vendor === 'openai' ? `openai/${engine.model}` : engine.vendor === 'bfl' ? `black-forest-labs/${engine.model}` : engine.model, resolution);
  if (engine.vendor === 'openrouter') return IMAGE_PRICE_USD[engine.model] ?? 0.15;
  if (engine.vendor === 'openai') return IMAGE_PRICE_USD[`openai/${engine.model}`] ?? 0.2;
  return IMAGE_PRICE_USD[`black-forest-labs/${engine.model}`] ?? 0.1;
}

async function openrouterImage(model, { image, prompt, aspectRatio, references = [], resolution, seed, again }, signal) {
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
  const provider = {
    // Повтор — к другому поставщику той же модели: первый запрос молчит у этого.
    ...(again && vendor === 'google' ? { ignore: ['google-ai-studio'] } : {}),
    ...(config.openrouter.dataCollection === 'deny' ? { data_collection: 'deny' } : {}),
  };
  if (Object.keys(provider).length) body.provider = provider;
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
  // Один медленный кадр бывает у любого движка — «остывает» тот, кто сплоховал дважды подряд.
  health.set(engine.id, { ...was, fails, until: fails >= 2 ? Date.now() + config.images.cooldownMs : was.until });
}

/**
 * Порядок на этот кадр: сначала движки в порядке настройки (лучшее качество первым), но без тех, кто сейчас
 * в «остывании» (подряд падал) или в среднем рисует дольше `slowMs`, — те в конце, в том же порядке.
 */
export function orderedEngines(engines, slowMs = config.images.slowMs, now = Date.now()) {
  const ready = [], slow = [], cooling = [];
  for (const engine of engines) {
    const h = health.get(engine.id);
    if (h && h.until > now) cooling.push(engine);
    else if (h && h.ms > slowMs) slow.push(engine);
    else ready.push(engine);
  }
  return [...ready, ...slow, ...cooling];
}

const costOf = (engine, params) => engineCost(engine, params.resolution || (engine.vendor === 'openai' ? undefined : config.images.resolution));

/**
 * Кадр любым движком, быстро и без вечного ожидания:
 * — движки по очереди (`orderedEngines`); ошибка — сразу следующий;
 * — движок молчит дольше `hedgeMs` — параллельно запускается следующий (если кадры помещаются в бюджет вызова),
 *   берётся первый готовый, остальные отменяются;
 * — общий срок `deadlineMs`: дольше — ошибка 504 «Повторить» (кредиты вернутся, готовое по ключу задачи не теряется).
 * `onStage({ engine, hedged })` — какой движок сейчас рисует (для журнала и статуса).
 */
export async function renderWithFallback(engines, params, { deadlineMs, hedgeMs, onStage } = {}) {
  const large = (params.resolution || config.images.resolution) === '4K';
  const hedge = hedgeMs ?? (large ? config.images.hedgeMs4K : config.images.hedgeMs);
  const limit = deadlineMs ?? (large ? config.images.deadlineMs4K : config.images.deadlineMs);
  let queue = orderedEngines(engines);
  const started = Date.now();
  const running = new Set(), asked = new Set();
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
      for (const run of running) run.controller.abort();
      running.clear();
      settle();
    };
    const fail = () => stop(() => reject(last ?? new ApiError(400, 'Этот генератор не подключён на сервере.')));
    // Следующий движок из очереди; false — запускать больше нечего (или не помещается в бюджет).
    const launch = () => {
      for (let i = 0; i < queue.length && !done; i += 1) {
        const engine = queue[i];
        const cost = costOf(engine, params);
        // Кадр этого движка не помещается в остаток бюджета вызова (с учётом уже рисующих) — следующий, но не сверх цены.
        if (cost + reserved > budgetLeft()) {
          if (running.size === 0) last = Object.assign(new ApiError(413, 'Этот кадр получился бы дороже своей цены — попробуйте ещё раз чуть позже.'), { budget: true });
          continue;
        }
        queue.splice(i, 1);
        reserved += cost;
        const controller = new AbortController();
        const run = { engine, controller, cost, at: Date.now() };
        running.add(run);
        onStage?.({ engine, hedged: running.size > 1 });
        const again = asked.has(engine.id);
        asked.add(engine.id);
        render(engine, again ? { ...params, again } : params, controller.signal).then((image) => {
          if (done) return;
          running.delete(run);
          for (const other of running) {
            console.warn(`[images] ${other.engine.id} cancelled: ${engine.id} was faster`);
            // Прерванный кадр подстраховки провайдер, скорее всего, уже посчитал: это расход сервера, не человека.
            addWaste(other.cost);
            if (other.engine.id !== engine.id && Date.now() - other.at >= hedge) noteFailure(other.engine, null, { slow: true });
          }
          noteSuccess(engine, Date.now() - run.at);
          stop(() => resolve({ image, engine }));
        }, (error) => {
          running.delete(run);
          reserved -= cost;
          if (done || error?.aborted) return;
          last = error;
          noteFailure(engine, error);
          console.warn(`[images] ${engine.id} failed: ${error.message}`);
          // Отказ по смыслу запроса и «занят» тот же движок сейчас повторит — второй раз его не просим.
          if (!error?.retryable || error.status === 429) queue = queue.filter((other) => other.id !== engine.id);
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
      hedgeTimer = setTimeout(launch, hedge * (queue[0].after || 1));
      hedgeTimer.unref?.();
    }
    const deadlineTimer = setTimeout(() => {
      for (const run of running) noteFailure(run.engine, null, { slow: true });
      const minutes = Math.max(1, Math.round(limit / 60_000));
      last = new ApiError(504, `ИИ рисовал дольше ${minutes} мин — остановили. Нажмите ещё раз: готовые кадры сохранены.`, { retryable: true });
      console.warn(`[images] deadline ${Date.now() - started} ms: ${[...running].map((run) => run.engine.id).join(', ') || 'nothing running'}`);
      fail();
    }, limit);
    deadlineTimer.unref?.();
    if (!launch()) fail();
  });
}
