// Детали отделки по кадрам скана (POST /v1/ai/scan-details): LiDAR даёт стены и проёмы, а мелочи — короба, выступы,
// балки, перепады потолка, плинтусы, рейки, уголки, трубы, радиаторы, розетки — ИИ находит на кадрах камеры.
// Приложение присылает до 12 кадров JPEG комнаты (каждый до 450 КБ) и что известно о комнате; ИИ‑зрение (строгий JSON)
// перечисляет всё, что видно, с видом (как PlanFeature.Kind в приложении), количеством, примерными размерами и рамкой
// на кадре. Сервер проверяет кадры, оставляет только известные виды и кадры, приводит размеры и рамки к допустимым.
// Лидар и ИИ в паре: к кадру приложение может приложить, что на нём нашёл лидар (`lidar`: номер, вид, размер, рамка);
// ИИ называет, что это на самом деле (`items[].lidar` — номер подсказки), или отвергает (`rejected`: мебель, пусто).
import * as ai from './ai.js';
import { ApiError } from './util.js';

/** Виды деталей — строго как PlanFeature.Kind (raw values) в приложении. */
export const KINDS = [
  'box', 'protrusion', 'ledge', 'niche', 'pilasterTrim', 'beam', 'crossbar', 'ceilingLevel', 'ceilingBox', 'slopedCeiling', 'cornice',
  'arch', 'transom', 'windowSill', 'step', 'podium', 'threshold', 'skirting', 'molding', 'rail', 'cornerProfile',
  'panelJoint', 'tileLedge', 'pipe', 'riser', 'radiator', 'radiatorBox', 'vent', 'socket', 'lightSwitch', 'spotlight',
  'lamp', 'curtainRail', 'other',
];
export const MAX_FRAMES = 12;
/** Кадр JPEG — до 450 КБ (в base64 это до 614 400 знаков). */
export const MAX_FRAME_BYTES = 450 * 1024;
const MAX_FRAME_BASE64 = Math.ceil(MAX_FRAME_BYTES / 3) * 4;
const MAX_ITEMS = 200;
export const MAX_TOKENS = 8_000;
/** Находки лидара, которые приложение показывает ИИ на кадрах: не больше 8 на кадр и 40 разных на запрос. */
export const MAX_LIDAR_PER_FRAME = 8;
export const MAX_LIDAR = 40;

const str = (value, max) => (typeof value === 'string' ? value : value == null ? '' : String(value)).replace(/\s+/g, ' ').trim().slice(0, max);

// ---------- запрос ----------

/**
 * Что лидар нашёл на этом кадре (приложение проецирует свои находки на кадр): номер «L1»…, вид, размер словами,
 * рамка на кадре и «лидар не уверен». Одна находка может быть на двух кадрах (тот же номер). Непонятное — пропускается.
 */
function lidarHints(list, used) {
  const out = [];
  for (const raw of Array.isArray(list) ? list : []) {
    if (out.length >= MAX_LIDAR_PER_FRAME) break;
    const id = str(raw?.id, 8);
    if (!/^L\d{1,3}$/.test(id) || out.some((hint) => hint.id === id)) continue;
    if (!used.has(id) && used.size >= MAX_LIDAR) continue;
    const kind = KINDS.includes(raw?.kind) && raw.kind !== 'other' ? raw.kind : '';
    const box = cleanBox(raw?.box);
    if (!kind || !box) continue;
    used.add(id);
    out.push({ id, kind, size: str(raw?.size, 80), box, unsure: raw?.unsure === true });
  }
  return out;
}

/** Проверка запроса: кадры (1…12, JPEG до 450 КБ, уникальные id), комната, язык. Плохое — 400 с понятным текстом. */
export function normalize(body = {}) {
  const list = Array.isArray(body?.frames) ? body.frames : [];
  if (list.length === 0) throw new ApiError(400, 'Нет кадров комнаты.');
  if (list.length > MAX_FRAMES) throw new ApiError(400, `Не больше ${MAX_FRAMES} кадров за раз.`);
  const ids = new Set();
  const lidarIds = new Set();
  const frames = list.map((frame, i) => {
    const n = i + 1;
    const id = str(frame?.id, 64) || `frame${n}`;
    if (ids.has(id)) throw new ApiError(400, `Повторяется номер кадра «${id}».`);
    ids.add(id);
    let image = typeof frame?.image === 'string' ? frame.image.trim() : '';
    image = image.replace(/^data:image\/[a-z]+;base64,/i, '');
    if (image.length > MAX_FRAME_BASE64 * 1.05 + 1_000) throw new ApiError(413, `Кадр ${n} больше 450 КБ — уменьшите его и попробуйте ещё раз.`);
    image = image.replace(/[\r\n]/g, '');
    if (image.length < 1_000) throw new ApiError(400, `Кадр ${n}: нет изображения.`);
    if (image.length > MAX_FRAME_BASE64 + 4) throw new ApiError(413, `Кадр ${n} больше 450 КБ — уменьшите его и попробуйте ещё раз.`);
    if (!/^[A-Za-z0-9+/]+={0,2}$/.test(image)) throw new ApiError(400, `Кадр ${n}: изображение повреждено.`);
    const head = Buffer.from(image.slice(0, 8), 'base64');
    if (head[0] !== 0xff || head[1] !== 0xd8) throw new ApiError(400, `Кадр ${n}: нужен JPEG.`);
    if (Buffer.byteLength(image, 'base64') > MAX_FRAME_BYTES) throw new ApiError(413, `Кадр ${n} больше 450 КБ — уменьшите его и попробуйте ещё раз.`);
    const out = { id, image, hint: str(frame?.hint, 200) };
    const lidar = lidarHints(frame?.lidar, lidarIds);
    if (lidar.length) out.lidar = lidar;
    return out;
  });
  const room = body?.room && typeof body.room === 'object' ? body.room : {};
  const height = Number(room.ceilingHeight);
  const walls = Number(room.walls);
  const lang = String(body?.language || 'ru').toLowerCase().split(/[-_]/)[0];
  return {
    frames,
    room: {
      name: str(room.name, 80),
      ceilingHeight: Number.isFinite(height) && height >= 1.5 && height <= 8 ? Math.round(height * 100) / 100 : null,
      walls: Number.isInteger(walls) && walls > 0 && walls <= 64 ? walls : null,
    },
    language: ['ru', 'en', 'es', 'zh'].includes(lang) ? lang : 'ru',
  };
}

// ---------- подсказка ----------

const LANGUAGE_NAMES = { en: 'English', es: 'Spanish', zh: 'Simplified Chinese' };

export const SYSTEM = `Ты — опытный прораб‑отделочник и сметчик. По кадрам одной комнаты, снятым при 3D‑сканировании (LiDAR уже измерил стены, пол, потолок, двери и окна), найди и перечисли КАЖДУЮ архитектурную и отделочную деталь, которая видна — всё, что влияет на отделку и смету, даже мелочь.

Ищи внимательно, по всей площади кадра, особенно в углах, у пола и у потолка:
- стены: короба (box) — у стены или в углу, от пола до потолка или до другого короба; выступы стены, пилоны и колонны у стены (protrusion); полки‑уступы на высоте — выступ не до потолка, сверху горизонталь (ledge); ниши (niche); обрамления и наличники выступов (pilasterTrim);
- потолок: балки (beam); поперечины, ригели от стены до стены (crossbar); перепады уровня потолка (ceilingLevel); короба на потолке, в том числе под шторы и подсветку (ceilingBox); наклонные скаты потолка — мансарда, скос под лестницей или крышей (slopedCeiling); потолочные плинтусы, карнизы и молдинги у потолка (cornice);
- проёмы: арки (arch); фрамуги — узкие окна над дверью или под потолком (transom); подоконники (windowSill);
- пол: ступени и перепады пола (step); подиумы (podium); пороги и стыки разных покрытий (threshold); плинтусы (skirting);
- отделка стен: молдинги на стенах (molding); рейки, реечные панели и профили панелей (rail); угловые профили и уголки (cornerProfile); стыки и раскладка панелей (panelJoint); уступы и полки в плитке, фартуки, выступы под инсталляцию (tileLedge);
- инженерия: трубы (pipe); стояки (riser); радиаторы (radiator); короба и экраны радиаторов (radiatorBox); вентрешётки и вытяжки (vent); розетки (socket); выключатели (lightSwitch); точечные светильники (spotlight); люстры и бра (lamp); вывод под свет — провод, патрон или лампочка без люстры — тоже lamp, с title «Вывод под свет»; карнизы для штор (curtainRail);
- что‑то встроенное, не подходящее ни под один вид, — other с понятным названием.

Правила:
- Мебель, технику, декор, шторы, ковры, вещи — НЕ перечисляй, если это не встроенная часть комнаты (встроенный шкаф в нише — это ниша; кухонный гарнитур — нет).
- Двери, окна и сами стены LiDAR уже знает — их не перечисляй (но подоконник, фрамугу, арку, порог — перечисляй).
- frame — номер кадра, на котором деталь видна лучше всего. Одну и ту же деталь, видную на нескольких кадрах, указывай ОДИН раз.
- Одинаковые мелочи на одном кадре (5 точечных светильников, 3 розетки в ряд) — одной строкой с count; разные по размеру или месту — отдельными строками.
- title — коротко по‑русски, как прораб скажет заказчику: «Короб в углу у окна», «Балка поперёк потолка», «Ступень в ванную 12 см», «Двойная розетка у пола».
- note — что важно для отделки и сметы (материал, высота над полом, что обойти или зашить); пусто, если нечего добавить.
- Размеры — в метрах, примерно, по известной высоте потолка, дверям (дверь ≈ 2,0–2,1 м × 0,8 м), розеткам (≈ 0,3 м от пола) и плитке; не можешь оценить — 0. lengthM — длина вдоль стены или потолка, widthM — ширина лицевой стороны, heightM — высота, depthM — насколько выступает или углубляется.
- Скат потолка (slopedCeiling): lengthM — длина нижнего края вдоль стены, depthM — заложение (по горизонтали от этой стены до верхнего края ската), heightM — подъём от нижнего края до плоского потолка (НЕ высота нижнего края от пола).
- box — рамка детали на кадре [x0, y0, x1, y1] в долях от 0 до 1 (x слева направо, y сверху вниз); не уверен — пустой массив.
- confidence — от 0 до 1: насколько уверен, что деталь есть и вид определён верно. Сомнительное тоже перечисляй, но с низкой уверенностью.
- Ничего не выдумывай: только то, что видно на кадрах.`;

/**
 * Лидар и ИИ в паре: лидар точно знает место и размер, но вид угадывает по форме сетки (короб, шкаф у стены и колонна
 * для него похожи); ИИ по кадру говорит, что это на самом деле. Правила добавляются, только если подсказки есть.
 */
export const LIDAR_RULES = `

Подсказки лидара. В подписи кадра может быть «Лидар на этом кадре»: L1, L2… — что лидар нашёл по форме сетки, с рамкой на этом кадре. Место и размер у лидара точные, а вид он угадывает по форме: короб, шкаф у стены и колонна, балка и карниз для него похожи; «лидар не уверен» — проверь особенно внимательно.
- Посмотри на каждую L… в её рамке. Это деталь — перечисли её ОДИН раз с правильным видом (kind — как на самом деле, даже если лидар назвал иначе), в lidar укажи её номер; размеры — 0 (их знает лидар); title и note — как обычно.
- Это мебель, техника, вещь, человек или в рамке ничего такого нет — номер в rejected, в items её не перечисляй.
- Не разглядеть (закрыто, смазано, тёмно) — ни в items, ни в rejected.
- У всех остальных деталей lidar — пустая строка.`;

/** Номера подсказок лидара в запросе (по порядку первого появления). */
export const lidarIdsOf = (input) => [...new Set(input.frames.flatMap((frame) => (frame.lidar || []).map((hint) => hint.id)))];

/** Схема ответа (строгая: всё обязательно, «не знаю» — 0, пустая строка или пустой массив). */
export function schema(ids, lidar = []) {
  return {
    type: 'object',
    properties: {
      items: {
        type: 'array',
        items: {
          type: 'object',
          properties: {
            frame: { type: 'string', enum: ids, description: 'номер кадра, где деталь видна лучше всего' },
            kind: { type: 'string', enum: KINDS },
            title: { type: 'string', description: 'коротко по‑русски' },
            note: { type: 'string', description: 'важное для отделки; пусто, если нечего' },
            count: { type: 'integer', description: 'сколько одинаковых на кадре; обычно 1' },
            lengthM: { type: 'number', description: 'м; 0 — не знаю' },
            widthM: { type: 'number', description: 'м; 0 — не знаю' },
            heightM: { type: 'number', description: 'м; 0 — не знаю' },
            depthM: { type: 'number', description: 'м; 0 — не знаю' },
            box: { type: 'array', items: { type: 'number' }, description: '[x0, y0, x1, y1] в долях 0..1; [] — не уверен' },
            confidence: { type: 'number', description: '0..1' },
            ...(lidar.length ? { lidar: { type: 'string', enum: ['', ...lidar], description: 'номер подсказки лидара (L1…); пусто — без подсказки' } } : {}),
          },
        },
      },
      ...(lidar.length ? { rejected: { type: 'array', items: { type: 'string', enum: lidar }, description: 'подсказки лидара: мебель, вещь или ничего нет' } } : {}),
    },
  };
}

export function prompt(input) {
  const { room, frames, language } = input;
  const about = [
    room.name && `Комната: ${room.name}.`,
    room.ceilingHeight && `Высота потолка по LiDAR: ${room.ceilingHeight} м.`,
    room.walls && `Стен: ${room.walls}.`,
    `Кадров: ${frames.length}.`,
  ].filter(Boolean).join(' ');
  const note = language === 'ru' ? '' : `\n\nLANGUAGE: write "title" and "note" in ${LANGUAGE_NAMES[language] || language} (construction terms customary there). Keep JSON keys and kind values exactly as specified.`;
  // Каждый кадр — своим сообщением: подпись с номером (и что на нём нашёл лидар), затем картинка.
  const lidar = lidarIdsOf(input);
  const messages = frames.map((frame, i) => ({
    role: 'user',
    text: `${i === 0 ? `${about}\n\n` : ''}Кадр «${frame.id}»${frame.hint ? ` — ${frame.hint}` : ''}${lidarLine(frame.lidar)}`,
    image: frame.image,
  }));
  messages.push({ role: 'user', text: 'Перечисли все детали по этим кадрам по правилам.' });
  return { system: SYSTEM + (lidar.length ? LIDAR_RULES : '') + note, messages, schema: schema(frames.map((frame) => frame.id), lidar) };
}

/** «Лидар на этом кадре: L1 — arch (лидар не уверен), ширина 0,9 м, рамка [0.2, 0.1, 0.5, 0.6]; L2 — …». */
function lidarLine(hints) {
  if (!hints?.length) return '';
  const parts = hints.map((hint) => `${hint.id} — ${hint.kind}${hint.unsure ? ' (лидар не уверен)' : ''}${hint.size ? `, ${hint.size}` : ''}, рамка [${hint.box.join(', ')}]`);
  return `\nЛидар на этом кадре: ${parts.join('; ')}.`;
}

// ---------- ответ ----------

const size = (value) => {
  const n = Number(value);
  return Number.isFinite(n) && n > 0.004 && n <= 30 ? Math.round(n * 1000) / 1000 : undefined;
};

/** Рамка [x0, y0, x1, y1] в долях 0..1 (рамку в 0..1000 или 0..100 тоже понимаем); пустая или бессмысленная — нет. */
export function cleanBox(box) {
  if (!Array.isArray(box) || box.length !== 4 || !box.every((v) => Number.isFinite(Number(v)))) return undefined;
  let values = box.map(Number);
  const max = Math.max(...values);
  if (max > 100.5) values = values.map((v) => v / 1000);
  else if (max > 1.5) values = values.map((v) => v / 100);
  values = values.map((v) => Math.min(1, Math.max(0, Math.round(v * 10_000) / 10_000)));
  let [x0, y0, x1, y1] = values;
  if (x1 < x0) [x0, x1] = [x1, x0];
  if (y1 < y0) [y0, y1] = [y1, y0];
  if (x1 - x0 < 0.002 || y1 - y0 < 0.002) return undefined;
  return [x0, y0, x1, y1];
}

/** Ответ ИИ → ответ приложению: известные кадры и виды, разумные размеры, рамки 0..1, уверенность 0..1. */
export function normalizeItems(raw, input) {
  const ids = input.frames.map((frame) => frame.id);
  const lidar = lidarIdsOf(input);
  const items = [];
  for (const item of Array.isArray(raw?.items) ? raw.items : []) {
    let frame = str(item?.frame, 64);
    // «Кадр 2» / «2» вместо id — по порядку присланных кадров.
    if (!ids.includes(frame)) {
      const n = Number.parseInt(frame.replace(/\D+/g, ''), 10);
      frame = Number.isInteger(n) && n >= 1 && n <= ids.length && !ids.some((id) => /^\d+$/.test(id)) ? ids[n - 1] : '';
    }
    if (!frame) continue;
    const kind = KINDS.includes(item?.kind) ? item.kind : 'other';
    const title = str(item?.title, 80);
    if (!title) continue;
    const out = { frame, kind, title };
    const note = str(item?.note, 240);
    if (note) out.note = note;
    const count = Math.round(Number(item?.count));
    out.count = Number.isFinite(count) && count >= 1 ? Math.min(count, 999) : 1;
    for (const key of ['lengthM', 'widthM', 'heightM', 'depthM']) {
      const value = size(item?.[key]);
      if (value !== undefined) out[key] = value;
    }
    const box = cleanBox(item?.box);
    if (box) out.box = box;
    const confidence = Number(item?.confidence);
    out.confidence = Number.isFinite(confidence) ? Math.round(Math.min(1, Math.max(0, confidence > 1 && confidence <= 100 ? confidence / 100 : confidence)) * 100) / 100 : 0.5;
    const hint = str(item?.lidar, 8);
    if (hint && lidar.includes(hint)) out.lidar = hint;
    items.push(out);
    if (items.length >= MAX_ITEMS) break;
  }
  if (!lidar.length) return { items };
  // Подсказки, которые ИИ счёл мебелью или пустым местом; названная деталью — не отвергнута.
  const named = new Set(items.map((item) => item.lidar).filter(Boolean));
  const rejected = [...new Set((Array.isArray(raw?.rejected) ? raw.rejected : []).map((id) => str(id, 8)))]
    .filter((id) => lidar.includes(id) && !named.has(id));
  return { items, rejected };
}

// ---------- вызов ----------

export async function analyze(input, built = prompt(input)) {
  const raw = await ai.json({
    system: built.system, messages: built.messages, schema: built.schema, name: 'scan_details',
    description: 'Детали отделки по кадрам комнаты', maxTokens: MAX_TOKENS, effort: 'medium',
    timeoutMs: Number(process.env.SCAN_DETAILS_TIMEOUT_MS || 150_000),
  });
  const result = normalizeItems(raw, input);
  const hints = lidarIdsOf(input).length;
  console.log(`[scan-details] ${input.frames.length} кадров → ${result.items.length} деталей`
    + (hints ? `; подсказок лидара ${hints}: названо ${result.items.filter((item) => item.lidar).length}, отвергнуто ${result.rejected.length}` : ''));
  return result;
}
