// Чтение снимков: счёт, план, смета, чек, дефекты… По имени инструмента приложения здесь решается, кто читает, какой формы
// ответ и сходится ли прочитанное: повторные метки, строки против итога, контур комнаты против подписанной площади. Не сошлось —
// тот же снимок читает запасная модель, и берётся ответ, который сходится лучше. Приложение получает ответ в прежнем виде,
// новое — только добавочными полями.
import * as ai from './ai.js';
import { config } from './config.js';
import { requireContent } from './empty-answers.js';
import * as openrouter from './providers/openrouter.js';

const OPUS = 'anthropic/claude-opus-5.6', SONNET = 'anthropic/claude-sonnet-5.6', SOL = 'openai/gpt-6.2-sol';
/** Инструмент → основная и запасная [модель, размышление]; `out` — обычный ответ в токенах, для цены до запуска. */
const READERS = {
  // Sol на low сдвигает метки; Sonnet в плотной пачке ставит лишние — его счёт просим проверить (weak).
  count_result: { main: [SOL, 'medium'], spare: [SONNET, 'medium'], out: 2_500, waits: [110_000, 75_000], weak: true },
  floor_plan: { main: [SONNET, 'medium'], spare: [SOL, 'medium'], out: 2_000 },
  // Длинную смету запасная отдаёт и оборванной — с пометкой truncated.
  quote: { main: [SONNET, 'low'], spare: [SOL, 'low'], out: 1_500, partial: true },
  receipt: { main: [SONNET, 'low'], spare: [SOL, 'low'], out: 1_000 },
  defects: { main: [SONNET, 'medium'], spare: [SOL, 'medium'], out: 1_500 },
  remark_fix: { main: [SONNET, 'low'], spare: [SOL, 'low'], out: 500 },
};
/** PHOTO_OPUS=on: Opus 5.6 точнее и считает быстрее, но поставщик хранит его запросы до 30 дней. На medium счёт втрое дольше. */
const WITH_OPUS = {
  count_result: { main: [OPUS, 'low'], spare: [SOL, 'medium'], out: 1_300 },
  defects: { main: [OPUS, 'medium'], spare: [SOL, 'medium'], out: 1_500 },
};
/** Сроки чтения основной и запасной моделью: вместе укладываются в ожидание приложения (200 с). */
const READ_MS = [90_000, 90_000];
const isOff = (name) => config.openrouter.photoReadersOff.includes(name);

/** Кто читает снимок этого инструмента; null — инструмент не про снимки или на сервере нет этих моделей (обычная цепочка). */
export function readerOf(name) {
  const table = config.openrouter.photoOpus && Object.hasOwn(WITH_OPUS, name) ? WITH_OPUS : READERS;
  const reader = Object.hasOwn(table, name) && !isOff(name) && ai.activeProviders().includes('openrouter') ? table[name] : null;
  return reader && openrouter.offers(reader.main[0]) && openrouter.offers(reader.spare[0]) ? { model: reader.main[0], ...reader } : null;
}
/** Инструменты, которые читает эта таблица (для цен). */
export const names = () => Object.keys(READERS).filter(readerOf);

const list = (value) => (Array.isArray(value) ? value : []);
const number = (value) => (Number.isFinite(Number(value)) ? Number(value) : 0);
const roubles = (value) => Math.round(value * 100) / 100;

// ---------- форма ответа ----------

/**
 * Поле, которого на снимке может не быть. Строгая схема требует его всегда: без null модель впишет ноль или догадку.
 * Слово nullable у Claude 5.6 — ошибка 400.
 */
const orNull = (field) => (field.anyOf || Array.isArray(field.type) ? field
  : field.enum || field.type === 'object' ? { anyOf: [field, { type: 'null' }] } : { ...field, type: [field.type, 'null'] });
function soften(node, fields) {
  for (const field of fields) if (node?.properties?.[field]) node.properties[field] = orNull(node.properties[field]);
}
const TEXT = { type: 'string' }, NUMBER = { type: 'number' }, INTEGER = { type: 'integer' };
/** Заменить фразы подсказки приложения; фразы нет (другая сборка) — подсказка остаётся как есть. */
const reword = (system, pairs) => pairs.reduce((text, [from, to]) => text.replace(from, to), system);

// ---------- счёт ----------

/** Точки парами чисел: ответ на две сотни торцов втрое короче и быстрее, чем {x, y, sure} на каждый. */
const COUNT_SCHEMA = { type: 'object', properties: {
  kind: { type: 'string', enum: ['rebar', 'pipe', 'board', 'timber', 'other'] }, objectName: TEXT,
  points: { type: 'array', items: { type: 'array', items: INTEGER } }, doubts: { type: 'array', items: INTEGER }, note: TEXT } };
const SURE = 'sure — false только там, где правда не видно, предмет это или тень, щель или край соседнего; у остальных true.';
const PAIRS = 'points — список пар [x, y] целыми числами, без пробелов и переносов. doubts — номера (с 0) тех точек, где правда не видно, предмет это или тень, щель или край соседнего; сомнений нет — пустой список.';

/** Расстояния от точки до четырёх ближайших, по возрастанию. */
function nearest(points, i) {
  const best = [];
  for (let j = 0; j < points.length; j += 1) {
    if (j === i) continue;
    const dx = points[i].x - points[j].x, dy = points[i].y - points[j].y, d = dx * dx + dy * dy;
    if (best.length === 4 && d >= best[3]) continue;
    let at = best.length;
    while (at > 0 && best[at - 1] > d) at -= 1;
    best.splice(at, 0, d);
    if (best.length > 4) best.pop();
  }
  return best.map(Math.sqrt);
}
/**
 * Метки вплотную друг к другу — ближе трети обычного шага вокруг: похоже, один предмет отмечен дважды. Совпавшие сливаются,
 * остальные остаются сомнительными (sure: false): рядом с толстым прутком бывает и тонкий. Шаг — меньшее из среднего по пачке
 * и расстояния до четвёртой соседней метки. Россыпь и малое число предметов шага не имеют.
 */
function closeMarks(points, packed) {
  const near = points.map((_, i) => nearest(points, i));
  const steps = near.map((d) => d[1] ?? 0).sort((a, b) => a - b);
  const step = packed && points.length >= 20 ? steps[points.length >> 1] : 0;
  const kept = [];
  let close = 0;
  points.forEach((point, i) => {
    const reach = Math.max(2, 0.3 * Math.min(step, near[i][3] ?? 0));
    const twins = near[i][0] < reach ? kept.filter((other) => Math.hypot(other.x - point.x, other.y - point.y) < reach) : [];
    const same = twins.find((other) => Math.hypot(other.x - point.x, other.y - point.y) < 2);
    if (twins.length) close += 1;
    if (!same) kept.push(twins.length ? { ...point, sure: false } : { ...point }); else if (point.sure) same.sure = true;
  });
  return { kept, close };
}
function takeCount(answer) {
  const doubts = new Set(list(answer?.doubts));
  const points = list(answer?.points).map((p, i) => (Array.isArray(p) ? { x: Number(p[0]), y: Number(p[1]), sure: !doubts.has(i) } : p))
    .filter((p) => Number.isFinite(p?.x) && Number.isFinite(p?.y));
  const { kept, close } = closeMarks(points, ['rebar', 'pipe', 'board', 'timber'].includes(answer?.kind));
  return { kind: answer?.kind ?? 'other', objectName: answer?.objectName ?? '', points: kept, note: answer?.note ?? '', ...(close ? { merged: close } : {}) };
}
/** Повторных меток больше одной из ста — модель сбилась со счёта. */
const lostCount = ({ points, merged = 0 }) => (!points.length ? null : merged > points.length / 100 ? merged / points.length : 0);
const COUNT_NOTE = {
  ru: { two: (a, b) => `Два счёта разошлись: ${a} и ${b} — проверьте метки.`, one: 'Счёт неточный — проверьте метки.' },
  en: { two: (a, b) => `Two counts differ: ${a} and ${b} — check the marks.`, one: 'The count is rough — check the marks.' },
  es: { two: (a, b) => `Dos recuentos no coinciden: ${a} y ${b}. Revisa las marcas.`, one: 'El recuento es aproximado: revisa las marcas.' },
  zh: { two: (a, b) => `两次计数不一致：${a} 和 ${b}，请检查标记。`, one: '计数不够准确，请检查标记。' },
};
function tellCount(answer, other, { lang, weak }) {
  const words = COUNT_NOTE[lang || 'ru'] || COUNT_NOTE.en;
  const a = answer.points.length, b = other?.points.length;
  const apart = other && Math.abs(a - b) > Math.max(a, b) / 100;
  const warning = apart ? words.two(a, b) : !other && (weak || lostCount(answer)) ? words.one : '';
  return { ...answer, ...(other ? { second: b } : {}), note: [answer.note, warning].filter(Boolean).join(' ') };
}

// ---------- чек и смета: строки против итога ----------

/** Строки, которых второе чтение не увидело с той же суммой: их и надо проверить глазами. */
function differs(lines, others, amount) {
  const rest = others.map((line) => roubles(amount(line)));
  return lines.flatMap((line, i) => {
    const at = rest.indexOf(roubles(amount(line)));
    if (at < 0) return [i];
    rest.splice(at, 1);
    return [];
  });
}
const withMismatch = (record, gap, lines, others, amount) => (gap ? { ...record, mismatch: gap, ...(others ? { differs: differs(lines, others, amount) } : {}) } : record);

const RECEIPT = { store: orNull(TEXT), date: orNull(TEXT), total: orNull(NUMBER), discount: orNull(NUMBER), category: TEXT,
  items: { type: 'array', items: { type: 'object', properties: { name: TEXT, sum: NUMBER, count: orNull(NUMBER), unit: orNull(TEXT) } } } };
const RECEIPT_SCHEMA = { type: 'object', properties: { ...RECEIPT, more: { type: 'array', items: { type: 'object', properties: RECEIPT } } } };
const DISCOUNT = 'discount — скидка по всему чеку одной суммой со знаком минус, скидки нет — null. Чего не видно или не разобрать — null, не угадывай.';
const SEVERAL = 'Чеков на фото несколько';

const itemSum = (item) => number(item?.sum);
const itemsTotal = (receipt) => list(receipt?.items).reduce((sum, item) => sum + itemSum(item), 0);
/** На сколько рублей итог чека больше своих строк (меньше — с минусом); до рубля — округление, null — сверять нечего. */
function receiptGap(receipt) {
  if (!(receipt?.total > 0) || !list(receipt.items).length) return null;
  const gap = roubles(receipt.total - itemsTotal(receipt) - number(receipt.discount));
  return Math.abs(gap) > 1 ? gap : 0;
}
const receipts = (answer) => [answer, ...list(answer?.more)];
function takeReceipt(answer) {
  const tidy = (receipt) => {
    const discount = -Math.abs(number(receipt?.discount));
    // Строки уже со скидкой, а «ваша скидка» внизу — для сведения: второй раз её не вычитаем.
    const shown = discount && Math.abs(receipt.total - itemsTotal(receipt)) <= 1;
    return { ...receipt, discount: discount && !shown ? discount : null };
  };
  return { ...tidy(answer), ...(Array.isArray(answer?.more) ? { more: answer.more.map(tidy) } : {}) };
}
function lostReceipt(answer) {
  const gaps = receipts(answer).map(receiptGap).filter((gap) => gap !== null);
  return gaps.length ? gaps.reduce((sum, gap) => sum + Math.abs(gap), 0) : null;
}
const DISCOUNT_LINE = { ru: 'Скидка', en: 'Discount', es: 'Descuento', zh: '折扣' };
function tellReceipt(answer, other, { lang, asked }) {
  const others = other ? receipts(other) : [];
  const [first, ...more] = receipts(answer).map((receipt, i) => {
    const told = withMismatch(receipt, receiptGap(receipt), list(receipt.items), others[i] && list(others[i].items), itemSum);
    if (asked?.properties?.discount) return told;
    // Приложение про скидку ещё не знает: она остаётся строкой чека, иначе покупки не сойдутся с итогом.
    const { discount, ...rest } = told;
    const line = { name: DISCOUNT_LINE[lang || 'ru'] || DISCOUNT_LINE.en, sum: discount, count: null, unit: null };
    return discount && list(rest.items).length ? { ...rest, items: [...rest.items, line] } : rest;
  });
  return { ...first, ...(Array.isArray(answer.more) ? { more } : {}) };
}

const lineSum = (line) => number(line?.quantity) * number(line?.price);
/** То же для сметы мастера: цена, посчитанная из суммы строки, округлена до копейки — допуск растёт с количеством. */
function quoteGap(quote) {
  const lines = list(quote?.lines);
  if (!(quote?.total > 0) || !lines.some(lineSum)) return null;
  const gap = roubles(quote.total - lines.reduce((sum, line) => sum + lineSum(line), 0));
  return Math.abs(gap) > 1 + lines.reduce((sum, line) => sum + Math.abs(number(line?.quantity)), 0) * 0.005 ? gap : 0;
}

// ---------- план ----------

const PLAN_WORDS = [
  ['Контур — по внутренним граням стен.', 'Контур — по внутренним граням стен, проёмы дверей в контур не заводи.'],
  ['Высота потолка — если указана, иначе не заполняй.', 'area — подписанная на плане площадь комнаты, не подписана — null. ceilingHeight — высота потолка, если указана, иначе null.'],
  ['только если он подписан (подвал — 0).', 'только если он подписан (подвал — 0), иначе null.'],
  ['doubts не заполняй.', 'doubts пустой.'],
];
const contourArea = (polygon) => Math.abs(list(polygon).reduce((sum, p, i, all) => { const q = all[(i + 1) % all.length]; return sum + p[0] * q[1] - q[0] * p[1]; }, 0)) / 2;
const signed = (plan) => list(plan?.rooms).flatMap((room, i) => (room?.area > 0 ? [i] : []));
/** Комнаты, контур которых не сошёлся с подписанной площадью: допуск 3 % и округление подписи до десятых. */
const wrongRooms = (plan) => signed(plan).filter((i) => { const { area, polygon } = plan.rooms[i]; return !(Math.abs(contourArea(polygon) - area) <= area * 0.03 + 0.05); });

// ---------- чтение ----------

/**
 * `ask` — подсказка и схема для модели; `take` — ответ в форму приложения; `lost` — насколько не сошлось (0 — сошлось, null —
 * сверять нечего); `beats` — взять ли второе чтение; `tell` — добавочные поля.
 */
const TOOLS = {
  count_result: { ask: (system) => ({ system: system.includes(SURE) ? system.replace(SURE, PAIRS) : `${system}\n${PAIRS}`, schema: COUNT_SCHEMA }), take: takeCount, lost: lostCount, tell: tellCount },
  receipt: {
    ask: (system, schema) => {
      const plain = system.replace(' (не видно — не пиши)', '');
      const told = plain.includes('discount —') ? plain : plain.includes(SEVERAL) ? plain.replace(SEVERAL, `${DISCOUNT} ${SEVERAL}`) : `${plain}\n${DISCOUNT}`;
      return { system: told, schema: { ...RECEIPT_SCHEMA, properties: { ...schema.properties, ...RECEIPT_SCHEMA.properties } } };
    },
    take: takeReceipt, lost: lostReceipt, beats: (rest) => rest === 0, tell: tellReceipt,
  },
  quote: {
    lost: (quote) => { const gap = quoteGap(quote); return gap === null ? null : Math.abs(gap); },
    // Итог сметы бывает и с НДС, и с ошибкой мастера: разница поменьше ещё не значит, что прочитано вернее.
    beats: (rest) => rest === 0,
    tell: (quote, other) => withMismatch(quote, quoteGap(quote), list(quote?.lines), other && list(other.lines), lineSum),
  },
  floor_plan: {
    ask: (system, schema) => {
      soften(schema, ['ceilingHeight', 'floor']);
      const room = schema.properties?.rooms?.items;
      // Площадь — до контура: модель пишет поля по порядку схемы и строит контур уже под неё.
      if (room?.properties) room.properties = { name: TEXT, area: orNull(NUMBER), ...room.properties };
      return { system: reword(system, PLAN_WORDS), schema };
    },
    lost: (plan) => (signed(plan).length ? wrongRooms(plan).length : null),
    beats: (rest, lost, other, plan) => rest < lost && signed(other).length - rest >= signed(plan).length - lost,
    tell: (plan) => { const wrong = wrongRooms(plan); return wrong.length ? { ...plan, mismatch: wrong } : plan; },
  },
  defects: {
    ask: (system, schema) => { soften(schema.properties?.defects?.items, ['norm']); return { system: reword(system, [['пункт, если уверен)', 'пункт, если уверен, иначе null)']]), schema }; },
  },
  room_size: {
    ask: (system, schema) => {
      soften(schema, ['entranceOnLong', 'yard']);
      soften(schema.properties?.openings?.items, ['offset', 'width', 'height', 'sill']);
      return { system: reword(system, [['чего не видно — не пиши', 'чего не видно — null'], ['Мерки нет — yard не пиши', 'Мерки нет — yard null'], ['если вход на длинной стене.', 'если вход на длинной стене, не видно — null.']]), schema };
    },
  },
};

/**
 * Прочитать снимок. `meta.model` — кто ответил; `second` — отдельное второе чтение по просьбе приложения: сразу запасной моделью.
 */
export async function read(name, { system, schema, lang, meta = {}, second = false, ...task }) {
  if (isOff(name)) return ai.json({ ...task, name, system, schema, meta });
  const tool = Object.hasOwn(TOOLS, name) ? TOOLS[name] : {}, reader = readerOf(name);
  const ask = { ...task, name, system, schema, ...tool.ask?.(system, structuredClone(schema)) };
  const by = (who) => ({ model: reader[who][0], effort: reader[who][1], exact: true, timeoutMs: (reader.waits || READ_MS)[who === 'main' ? 0 : 1], ...(who === 'spare' && reader.partial ? { partial: true } : {}) });
  const take = (answer) => (tool.take ? tool.take(answer) : answer);
  const tell = (answer, other = null, weak = false) => (tool.tell ? tool.tell(answer, other, { lang, asked: schema, weak }) : answer);
  if (!reader) return tell(take(await ai.json({ ...ask, meta })));
  if (second) return tell(take(await openrouter.json({ ...ask, ...by('spare'), meta })), null, reader.weak);

  // Мимо общей цепочки: GigaChat и YandexGPT ответили бы в той же форме, но выдуманными числами.
  meta.provider = 'openrouter';
  const answer = take(await openrouter.json({ ...ask, ...by('main'), spare: by('spare'), meta }));
  // Сошлось, сверять нечего или запасная уже отвечала вместо основной — второго чтения не нужно.
  const lost = tool.lost?.(answer);
  if (!lost || meta.spare) return tell(answer, null, meta.spare && reader.weak);
  const again = {};
  const other = await openrouter.json({ ...ask, ...by('spare'), meta: again }).then((raw) => requireContent(name, take(raw), lang))
    .catch((error) => { console.warn(`[photo] ${name}: ${error.message}`); return null; });
  const rest = other && tool.lost(other);
  console.log(`[photo] ${name}: не сошлось на ${roubles(lost)}, второе чтение — ${rest === null ? 'не помогло' : roubles(rest)}`);
  if (rest === null) return tell(answer);
  if (!(tool.beats ? tool.beats(rest, lost, other, answer) : rest < lost)) return tell(answer, other);
  Object.assign(meta, again); // и чей ответ, и целый ли он
  return tell(other, answer);
}
