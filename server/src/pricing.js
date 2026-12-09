// Цена по размеру задачи (с 04.12, сборки приложения от PRICING_V2_BUILD): кредиты = себестоимость ЭТОЙ задачи × (1 + наценка)
// / чистыми за кредит. Наценка постоянная — правило владельца: +150 % на функции, +100 % на смету по документам; маржа не
// меняется от рендера большого дома до кадра обычной комнаты. Себестоимость до вызова — по токенам и кадрам задачи (модель,
// движок и разрешение кадра, длина текста, число фото, позиции без готовой цены, листы, минуты видеокарты); после вызова —
// по факту (счёт OpenRouter): вышло дешевле — разница возвращается, дороже — дописывается из запаса (billing.settle).
/** Чистыми за кредит, ₽ — та же опора, что в правиле владельца (сайт; App Store при комиссии 15 %). */
export const NET_RUB_PER_CREDIT = 10;
/** ₽ за $1 расходов на ИИ (курс + комиссия пополнения OpenRouter) — как в billing.RUB_PER_USD_COST. */
export const RUB_PER_USD = Number(process.env.BILLING_RUB_PER_USD_COST || 90);
/** Наценка: смета по документам +100 %, всё остальное +150 %. */
export const MARKUP = { smeta: 1.0, default: 1.5 };
export const markup = (kind) => MARKUP[kind] ?? MARKUP.default;
/**
 * Комиссия Apple: 30 % (15 % — в программе App Store Small Business: APPLE_SMALL_BUSINESS=1) и худшая цена кредита —
 * сколько минимум приносит 1 кредит чистыми (после комиссий и налога) в самом невыгодном канале. billing.js берёт отсюда.
 */
export const APPLE_COMMISSION = Number(process.env.APPLE_COMMISSION || (process.env.APPLE_SMALL_BUSINESS === '1' ? 0.15 : 0.3));
export const CREDIT_FLOOR_RUB = Number(process.env.BILLING_CREDIT_FLOOR_RUB || (APPLE_COMMISSION <= 0.15 ? 8 : 6.5));
/**
 * Чистыми за кредит, от которых считается наценка: функции — 10 ₽ (сайт); смета — худший канал (App Store), чтобы +100 %
 * чистыми приходило всегда (правило владельца 04.12: «на смету сделай 100 % чистыми, чтобы приходило»).
 */
export const netPerCredit = (kind) => (kind === 'smeta' ? CREDIT_FLOOR_RUB : NET_RUB_PER_CREDIT);

/** Кредиты за себестоимость в ₽ с постоянной наценкой; меньше 1 кредита не бывает. */
export function creditsForRub(kind, rub) {
  const exact = ((Number(rub) || 0) * (1 + markup(kind))) / netPerCredit(kind);
  return Math.max(1, Math.ceil(exact - 1e-6));
}
export const creditsForUsd = (kind, usd) => creditsForRub(kind, (Number(usd) || 0) * RUB_PER_USD);

// MARK: Кадры (рендер, фотореализм, панорама 360°)

/**
 * Цена одного кадра, $, по движку и разрешению. Замер по data/costs.log (02–04.12, счёт OpenRouter): Nano Banana 2.1 —
 * 2K ≈ $0,062, 4K ≈ $0,090; Nano Banana Pro — 2K ≈ $0,141 (1 120 токенов картинки × $120/млн + размышление), 4K — 2 000
 * токенов ≈ $0,25. Остальные — по прайсу OpenRouter. Неизвестный движок считаем дорогим.
 */
export const FRAME_USD = {
  'google/gemini-nano-banana-2.1': { '1K': 0.05, '2K': 0.064, '4K': 0.092 },
  'google/gemini-3-pro-image': { '1K': 0.142, '2K': 0.142, '4K': 0.25 },
  'google/gemini-3.1-flash-image': { '1K': 0.075, '2K': 0.105, '4K': 0.155 },
  'openai/gpt-image-2.6-sunburst': { '1K': 0.17, '2K': 0.17, '4K': 0.17 },
  'gpt-image-2.6-sunburst': { '1K': 0.17, '2K': 0.17, '4K': 0.17 },
  'bytedance-seed/seedream-5-0-pro': { '1K': 0.05, '2K': 0.05, '4K': 0.06 },
  'black-forest-labs/flux-3-image': { '1K': 0.04, '2K': 0.06, '4K': 0.12 },
  'flux-3-image': { '1K': 0.04, '2K': 0.06, '4K': 0.12 },
};
const UNKNOWN_FRAME = { '1K': 0.2, '2K': 0.2, '4K': 0.3 };
export const RESOLUTIONS = ['1K', '2K', '4K'];

/** Кадр этим движком в этом разрешении, $ (+ ввод: основа и образцы — копейки, но длинная инструкция — нет). */
export function frameUsd(model, resolution = '2K', { promptChars = 0, references = 0 } = {}) {
  const table = FRAME_USD[model] || FRAME_USD[String(model || '').split('/').pop()] || UNKNOWN_FRAME;
  const res = RESOLUTIONS.includes(resolution) ? resolution : '2K';
  // Ввод: ≈ 2,5 знака на токен, каждая картинка ≈ 1 600 токенов, по $2/млн (у Nano Banana Pro; у остальных дешевле).
  const input = ((promptChars / 2.5) + (1 + references) * 1_600) * 2e-6;
  return table[res] + input;
}

// MARK: Текст и разбор фото (дизайн‑концепция, план по картинке, разбор фото, вопрос, свой материал, крыша по фото)

/**
 * Ответ модели (с размышлением), токенов — по средним из data/costs.log: дизайн‑концепция и план (размышление «среднее») ≈ 5 500,
 * разбор фото (размышление «высокое») ≈ 5 000, вопрос ≈ 1 800, помощник ≈ 600, «свой материал» и крыша по фото ≈ 1 500,
 * голосовой помощник (фраза + действия JSON, размышление «низкое») ≈ 700 — оценка до замеров по data/costs.log.
 */
export const EXPECTED_OUT = { json: 5_500, vision: 5_000, chat: 1_800, helper: 600, assistant: 700, material: 1_500, houseRoof: 1_500 };
/** Токены запроса — как в providers/openrouter.js: русский текст ≈ 2,5 знака на токен, картинка ≈ 1 600 токенов. */
export const inputTokens = (chars = 0, images = 0) => Math.ceil((Number(chars) || 0) / 2.5) + (Number(images) || 0) * 1_600;

/** Вызов модели, $: вход по цене модели `price` ({prompt, completion, request} за токен) + ожидаемый ответ (не больше maxTokens). */
export function textUsd(price, { chars = 0, images = 0, out, maxTokens } = {}) {
  const p = price || { prompt: 10e-6, completion: 50e-6 };
  const answer = Math.min(Number(out) || 1_000, Number(maxTokens) || Infinity);
  return inputTokens(chars, images) * p.prompt + answer * p.completion + (p.request || 0);
}

// MARK: Цены рынка со ссылками

/**
 * Позиции без готовой цены ищутся в интернете пачками по 5 (Haiku + поиск, ≈ $0,06 за запрос), не найденные — по одной
 * (повторный запрос). Готовые цены из кэша (30 дней) — бесплатно. Замер 26.11–03.12: $0,058–0,065 за запрос.
 */
export const PRICE_SEARCH_USD = 0.062;
export function priceSearchUsd(missing) {
  const n = Math.max(0, Number(missing) || 0);
  if (!n) return 0;
  return (Math.ceil(n / 5) + Math.ceil(n * 0.3)) * PRICE_SEARCH_USD;
}

// MARK: Видеокарта (RTX 4090 ≈ 90 ₽/ч = 1,5 ₽/мин, посекундно)

export const GPU_RUB_PER_MIN = 1.5;
/** Фото‑3D: ≈ 3 мин на запуск + 0,17 мин на фото (замер: 12 фото — 5 мин, 29 фото — 8 мин) + передача ≈ 1 ₽. */
export const photo3dRub = (images) => (3 + 0.17 * Math.max(0, Number(images) || 0)) * GPU_RUB_PER_MIN + 1;
/** Кино‑прогулка: ≈ 0,5 ₽ за кадр + 1,5 ₽ на задание. */
export const walkRub = (frames) => 1.5 + 0.5 * Math.max(1, Number(frames) || 8);

// MARK: Себестоимость задачи до вызова

/**
 * Себестоимость задачи, $, по её размеру. `units.task`:
 *  frame — {model, resolution, promptChars, references};
 *  text  — {price (цена модели за токен), chars, images, out?, maxTokens?};
 *  priceEstimate — {missing};
 *  photo3d — {images}; walk — {frames}.
 */
export function estimateUsd(kind, units = {}) {
  if (kind === 'imageEdit' || kind === 'image') return frameUsd(units.model, units.resolution, units);
  if (kind === 'priceEstimate') return priceSearchUsd(units.missing ?? units.items);
  if (kind === 'photo3d') return photo3dRub(units.images) / RUB_PER_USD;
  if (kind === 'walk') return walkRub(units.frames) / RUB_PER_USD;
  if (units.price) return textUsd(units.price, { ...units, out: units.out ?? EXPECTED_OUT[kind] ?? 1_500 });
  return 0;
}

/** Цена задачи в кредитах (до вызова): себестоимость задачи × (1 + наценка) / 10 ₽. */
export const quote = (kind, units = {}) => creditsForUsd(kind, estimateUsd(kind, units));
