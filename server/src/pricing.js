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
/** Точные (дробные) кредиты за себестоимость — для многокадровых задач: округляется итог задачи, а не каждый кадр. */
export const exactCreditsForUsd = (kind, usd) => ((Number(usd) || 0) * RUB_PER_USD * (1 + markup(kind))) / netPerCredit(kind);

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
  // Nano Banana 3 — та же цена токена картинки, что у 2.1 ($30/млн): до замеров по data/costs.log считаем как 2.1.
  'google/gemini-nano-banana-3': { '1K': 0.05, '2K': 0.064, '4K': 0.092 },
  // Seedream 5.0 Pro рисует не больше 2K (providers/images.js: modelResolution) — кадр «4K» у неё выходит в 2K.
  // Замер 14.12.2026 (эскиз + чертёж, 2K): $0,093 за кадр — 2K идёт по тарифу «высокое разрешение» $0,09 плюс
  // $0,003 за каждую входную картинку, а не $0,045, как 1K. Было 0,05: кадр резервировался и считался вдвое дешевле.
  'bytedance-seed/seedream-5-0-pro': { '1K': 0.05, '2K': 0.1, '4K': 0.1 },
  // FLUX 3 — прайс OpenRouter на 14.12.2026: 1K $0,048, 2K $0,10, 4K $0,607 (было 0,04 / 0,06 / 0,12: кадр 4K
  // обходился впятеро дороже, чем считалось). С настоящей ценой кадр 4K не помещается в бюджет вызова — FLUX 3 его
  // не рисует (renderWithFallback), а не рисует в убыток.
  'black-forest-labs/flux-3-image': { '1K': 0.048, '2K': 0.1, '4K': 0.607 },
  'flux-3-image': { '1K': 0.048, '2K': 0.1, '4K': 0.607 },
  // FLUX 3.1, режим quality: 1K $0,015, 2K $0,03, 4K $0,14 — новее FLUX 3 и в 3–4 раза дешевле.
  'black-forest-labs/flux-3-1-image': { '1K': 0.015, '2K': 0.03, '4K': 0.14 },
  'flux-3-1-image': { '1K': 0.015, '2K': 0.03, '4K': 0.14 },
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

// MARK: Смета по документам — цена по содержанию (позиции), а не по листам

/**
 * Себестоимость сметы по документам, $, — по тому, что в документах: сколько листов с объёмами и сколько позиций они дадут.
 * Лист с сотней строк спецификации стоит дороже листа с десятью, титул и общие данные — бесплатно (их не читают).
 * Оценку считает «Считаем позиции…» (smeta.triagePages) до списания; итог всё равно сверяется по факту (billing.settle).
 * Сама сортировка — за счёт сервера (Haiku 5.5, $0,1 / $0,5, по 4 листа за вызов: картинка 1 600 + 500 текстового слоя
 * ≈ 2 100 ток. × $0,1 + ответ ≈ 300 × $0,5 ≈ $0,0004 за лист; таблицы и перечни текстом — бесплатно, по строкам).
 *
 * Цены (OpenRouter, $ за 1 млн токенов вход / выход; размышление — по цене выхода): Gemini 4 Carbon 4 / 20,
 * GPT‑6.2 Sol 2 / 10, Opus 5.5 4 / 20, Sonnet 5.5 2 / 10; цены рынка — DeepSeek V4.1 Flash 0,02 / 0,2 + веб‑поиск Exa
 * $0,007 за запрос (до 10 результатов). Токены: картинка листа ≈ 1 600, русский текст ≈ 2,5 знака на токен.
 *
 * Чтение (один основной чтец; второй, независимый, — только где первый сомневается):
 *  • лист чертежа (Gemini, размышление high): вход 1 600 картинка + 600 текстовый слой + 500 доля инструкции = 2 700 × $4 =
 *    $0,0108; размышление ≈ 3 000 × $20 = $0,060 → $0,071; второе чтение GPT‑6.2 Sol на ≈ 35 % листов:
 *    (2 700 × $2 + 2 500 × $10) × 0,35 = $0,0106 → drawingPage = $0,082;
 *  • позиция с чертежа: строка ВОР с формулой ≈ 70 + размышление ≈ 100 = 170 ток. × $20 = $0,0034, второе чтение
 *    0,35 × 170 × $10 = $0,0006 → drawingPosition = $0,0040;
 *  • таблица без текстового слоя (скан спецификации; Gemini medium): 2 700 × $4 + 1 200 × $20 = $0,035, второе чтение
 *    ≈ 10 % → scanPage = $0,036; позиция — 100 ток. × $20 + 0,1 × 100 × $10 = scanPosition $0,0021;
 *  • таблица с текстовым слоем, Excel, перечень текстом (Sonnet, без картинок, размышление low, до 120 строк за вызов):
 *    строка 45 ток. × $2 + ответ 75 × $10 = textPosition $0,0008; вызов — инструкция 1 200 × $2 + размышление 1 200 × $10 =
 *    textChunk $0,015; описание словами (ТЗ, размышление medium) — ещё description $0,03.
 * Дальше на каждую позицию (position $0,0093):
 *  • сводка ВОР патчем (Opus: строка таблицы 35 ток. × $4 + доля патча 10 × $20) — $0,00034;
 *  • нормы расхода (Sonnet medium, по 12 работ: вход (2 200 / 12 + 60) × $2, ответ (150 + 2 000 / 12) × $10) — $0,0037
 *    (работа, уже нормированная за 60 дней, берётся из кэша бесплатно — оценка это не учитывает, итог — по факту);
 *  • цены рынка: ≈ 2,1 строки на позицию (работа + ≈ 1 новый материал + доля техники и рейсов); запрос $0,0085
 *    (Exa 0,007 + DeepSeek) на 8 строк = $0,00106 + повтор ≈ 20 % строк парами 0,2 × 0,0085 / 2 = $0,00085 →
 *    $0,0019 за строку → $0,0040;
 *  • вход снабженца и аудитора 125 ток. × $2 — $0,00025; ценовой аудитор только по крупным и сомнительным строкам (≈ 30 %):
 *    0,3 × 2,1 × (80 × $2 + 70 × $10) + повторный поиск ≈ 12 % строк — $0,0010.
 * Один раз на смету (base): сводка Opus (инструкция 1 000 × $4 + размышление 4 000 и патч 1 000 × $20) $0,104 + снабженец
 * (1 200 × $2 + 4 500 × $10) $0,047 + аудитор (1 000 × $2 + 5 500 × $10) $0,057 + работы аудитора (нормы и цены ≈ 5 работ)
 * $0,04 + ценовой аудитор (вызов) $0,035 = $0,283; без чертежей сводку делает Sonnet — baseText $0,231.
 * Продолжение после остановки (объёмы и нормы сохранены): только цены, проверка и аудит — resumePosition $0,0053.
 *
 * Было (два чтеца high на каждом листе, Opus переписывал всю ВОР, проверка каждой цены, снабженец дважды): лист $0,101
 * (и титул тоже), позиция $0,021, база $0,32 — 10 листов чертежей на 150 позиций ≈ $4,48; стало ≈ $3,10. Таблица на
 * 3 листа и 100 строк: было ≈ $2,72, стало ≈ $1,26. Константы уточняются по data/costs.log (kind smeta: est — оценка, usd — факт).
 */
export const SMETA_USD = {
  base: 0.283, baseText: 0.231,
  drawingPage: 0.082, drawingPosition: 0.004,
  scanPage: 0.036, scanPosition: 0.0021,
  textChunk: 0.015, textPosition: 0.0008, description: 0.03,
  position: 0.0093, resumePosition: 0.0053,
};
/**
 * Себестоимость сметы, $, по разбору документов. units: {drawingPages, drawingPositions, scanPages, scanPositions,
 * textChunks, textPositions, descriptions, resumeWorks}. resumeWorks — объёмы и нормы уже посчитаны (продолжение).
 */
/**
 * Точная перепроверка цен (smeta.verifyPrices): крупные и сомнительные строки ищет модель со встроенным поиском пачками
 * по 5 (PRICE_SEARCH_USD за запрос, +20 % на повтор не найденных). В оценке — ожидаемое число строк: четверть от
 * ≈ 2,1 строки на позицию (80 % суммы дают 15–25 % строк, плюс помеченные аудитором), не меньше 10 и не больше 80:
 * 20 позиций ≈ $0,16, 75 ≈ $0,59, 150 и больше ≈ $1,17. Потолок в коде — 40 % строк (smeta.strongLimit); списание по факту.
 */
export const SMETA_VERIFY_LINES_MAX = 80;
export function smetaVerifyUsd(positions) {
  const n = Math.max(0, Number(positions) || 0);
  if (!n) return 0;
  const lines = Math.min(SMETA_VERIFY_LINES_MAX, Math.max(10, 0.25 * 2.1 * n), Math.ceil(2.1 * n));
  return (lines / 5) * PRICE_SEARCH_USD * 1.2;
}
export function smetaUsd(units = {}) {
  const n = (key) => Math.max(0, Number(units[key]) || 0);
  const c = SMETA_USD;
  if (n('resumeWorks')) return c.base - 0.104 + n('resumeWorks') * c.resumePosition + smetaVerifyUsd(n('resumeWorks'));
  const positions = n('drawingPositions') + n('scanPositions') + n('textPositions');
  const vision = n('drawingPages') + n('scanPages');
  return smetaVerifyUsd(positions) + (vision ? c.base : c.baseText)
    + n('drawingPages') * c.drawingPage + n('drawingPositions') * c.drawingPosition
    + n('scanPages') * c.scanPage + n('scanPositions') * c.scanPosition
    + n('textChunks') * c.textChunk + n('textPositions') * c.textPosition + n('descriptions') * c.description
    + positions * c.position;
}
/** Потолок списания сметы: оценка + 30 % (не меньше +3 кредитов). Дороже потолка — за счёт сервера, дешевле — возврат. */
export const smetaCap = (credits) => Math.max(credits + 3, Math.ceil(credits * 1.3 - 1e-9));
/**
 * Сколько ждать, мин: чтение листов (по 2 параллельно) и поиск цен растут с объёмом, остальное — постоянное. Точная
 * перепроверка крупных строк — ещё 1–3 мин (до 16 запросов по ≈ 40 с, по 6 одновременно, и повтор не найденных).
 */
export const smetaMinutes = (units = {}) => {
  const n = (key) => Math.max(0, Number(units[key]) || 0);
  const positions = n('drawingPositions') + n('scanPositions') + n('textPositions') + n('resumeWorks');
  return Math.min(90, Math.max(3, Math.ceil(2 + 0.4 * (n('drawingPages') + n('scanPages')) + 0.04 * positions + (positions ? Math.min(3, 1 + positions / 75) : 0))));
};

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
