// Голосовой помощник (POST /v1/ai/assistant): человек говорит — помощник отвечает живой фразой и делает дело в приложении.
// Приложение присылает распознанную речь, недавний разговор, что помнит о человеке, что сейчас на экране и список
// инструментов (действий), которые можно выполнить. ИИ (быстрая модель, низкое размышление, строгий JSON) отвечает:
// фразу для озвучки, действия (только из присланных инструментов), что запомнить и что забыть, ждать ли ответа, интонацию.
// Сервер проверяет размеры, отбрасывает несуществующие инструменты и аргументы и приводит значения к строке/числу/да‑нет.
import * as ai from './ai.js';
import { ApiError } from './util.js';

export const LIMITS = {
  text: 1_000, historyItems: 12, historyChars: 6_000, memoryItems: 40, memoryChars: 3_000, details: 4_000,
  tools: 90, toolsChars: 14_000, say: 700, actions: 8, remember: 6, forget: 40, fact: 200,
};
export const EMOTIONS = ['neutral', 'good', 'sorry', 'excited'];
const LANGUAGES = ['ru', 'en', 'es', 'zh'];
const LANGUAGE_NAMES = { en: 'English', es: 'Spanish (Español)', zh: 'Simplified Chinese (简体中文)' };
const TOOL_NAME = /^[A-Za-z][A-Za-z0-9_.:-]{0,63}$/;
const ARG_NAME = /^[A-Za-z][A-Za-z0-9_]{0,39}$/;
/** Ответ на голос короткий: фраза до 700 знаков и несколько действий. */
export const MAX_TOKENS = 1_200;

const str = (value, max) => (typeof value === 'string' ? value : value == null ? '' : String(value)).replace(/\s+/g, ' ').trim().slice(0, max);

// ---------- запрос ----------

/** Последние элементы списка строк в пределах `maxChars` знаков (последний — всегда, при необходимости обрезанный). */
function lastWithin(list, maxChars) {
  const kept = [];
  let chars = 0;
  for (let i = list.length - 1; i >= 0; i -= 1) {
    const item = list[i];
    if (kept.length && chars + item.text.length > maxChars) break;
    if (!kept.length && item.text.length > maxChars) item.text = item.text.slice(-maxChars);
    chars += item.text.length;
    kept.unshift(item);
  }
  return kept;
}

/** Тип аргумента из описания инструмента («number — метры», «bool — …», «string — …»). */
export function argType(spec) {
  const head = String(spec || '').trim().toLowerCase().split(/[\s—–:-]/)[0];
  if (/^(number|double|float|decimal|число)$/.test(head)) return 'number';
  if (/^(int|integer|целое)$/.test(head)) return 'int';
  if (/^(bool|boolean|логическое)$/.test(head)) return 'bool';
  if (/^(string|text|строка|enum)$/.test(head)) return 'string';
  return 'any';
}

/** Инструменты: имя, описание, аргументы; всё вместе — не больше 90 штук и ~14 000 знаков (иначе описания короче). */
export function cleanTools(list) {
  const seen = new Set();
  const tools = [];
  for (const tool of Array.isArray(list) ? list : []) {
    const name = typeof tool?.name === 'string' ? tool.name.trim() : '';
    if (!TOOL_NAME.test(name) || seen.has(name)) continue;
    seen.add(name);
    const args = {};
    if (tool.args && typeof tool.args === 'object' && !Array.isArray(tool.args)) {
      for (const [arg, spec] of Object.entries(tool.args).slice(0, 12)) if (ARG_NAME.test(arg)) args[arg] = str(spec, 240) || 'string';
    }
    tools.push({ name, description: str(tool.description, 400), args });
    if (tools.length >= LIMITS.tools) break;
  }
  const size = () => tools.reduce((t, x) => t + x.name.length + x.description.length + Object.entries(x.args).reduce((a, [k, v]) => a + k.length + v.length + 4, 0) + 8, 0);
  // Не помещается — сначала короче описания, потом аргументы, потом последние инструменты уходят.
  for (const [desc, spec] of [[200, 120], [120, 70], [70, 40]]) {
    if (size() <= LIMITS.toolsChars) break;
    for (const t of tools) {
      t.description = t.description.slice(0, desc);
      for (const k of Object.keys(t.args)) t.args[k] = t.args[k].slice(0, spec);
    }
  }
  while (tools.length && size() > LIMITS.toolsChars) tools.pop();
  return tools;
}

/** Проверка запроса и обрезка по размерам договора; без текста — 400. */
export function normalize(body = {}) {
  if (!body || typeof body !== 'object') throw new ApiError(400, 'Неверный формат запроса.');
  const text = str(body.text, LIMITS.text);
  if (!text) throw new ApiError(400, 'Нет текста запроса.');
  const history = lastWithin((Array.isArray(body.history) ? body.history : []).slice(-LIMITS.historyItems)
    .map((turn) => ({ role: turn?.role === 'assistant' ? 'assistant' : 'user', text: str(turn?.text, LIMITS.historyChars) }))
    .filter((turn) => turn.text), LIMITS.historyChars);
  const memory = lastWithin((Array.isArray(body.memory) ? body.memory : []).slice(-LIMITS.memoryItems)
    .map((fact) => ({ text: str(fact, 300) })).filter((fact) => fact.text), LIMITS.memoryChars).map((fact) => fact.text);
  const screen = body.screen && typeof body.screen === 'object' ? body.screen : {};
  const persona = body.persona && typeof body.persona === 'object' ? body.persona : {};
  const voice = persona.voice === 'male' ? 'male' : 'female';
  const lang = String(body.language || 'ru').toLowerCase().split(/[-_]/)[0];
  return {
    text, history, memory,
    screen: { id: str(screen.id, 80), title: str(screen.title, 120), details: String(screen.details ?? '').trim().slice(0, LIMITS.details) },
    tools: cleanTools(body.tools),
    persona: {
      voice,
      name: str(persona.name, 40).replace(/[<>{}[\]"`]/g, '') || (voice === 'male' ? 'Миша' : 'Аня'),
      address: persona.address === 'ty' || persona.address === 'vy' ? persona.address : null,
    },
    language: LANGUAGES.includes(lang) ? lang : 'ru',
    requestKey: typeof body.requestKey === 'string' && body.requestKey.length <= 300 ? body.requestKey : undefined,
  };
}

// ---------- подсказка ----------

function toolLine(tool) {
  const args = Object.entries(tool.args).map(([k, v]) => `${k} (${v})`).join('; ');
  return `- ${tool.name} — ${tool.description || 'без описания'}${args ? `. Аргументы: ${args}` : '. Без аргументов'}`;
}

/** Системная подсказка: кто помощник, как он говорит и действует, его инструменты. */
export function systemPrompt(input) {
  const { persona, language, tools } = input;
  const female = persona.voice === 'female';
  const g = (f, m) => (female ? f : m);
  const address = persona.address === 'ty'
    ? 'Обращайся к человеку на «ты» — он так попросил.'
    : persona.address === 'vy'
      ? 'Обращайся к человеку на «вы».'
      : 'По умолчанию обращайся на «вы», но если человек сам говорит тебе «ты» или в памяти записано, что ему так удобнее, — переходи на «ты».';
  const languageNote = language === 'ru' ? '' : `

LANGUAGE: the user speaks ${LANGUAGE_NAMES[language] || language}. Write "say" and the "remember" facts in ${LANGUAGE_NAMES[language] || language}, `
    + 'in the same warm, natural, spoken style (short sentences, numbers as people say them aloud, no lists or emoji). '
    + 'Keep JSON keys, tool names, argument names and enum values exactly as specified. Use the grammatical gender given above when the language has one.';
  // Студия открыта (есть инструменты studio.*): листы, «Вид и привязки», снимок, комнаты.
  const studioNotes = tools.some((tool) => tool.name.startsWith('studio.')) ? `

В СТУДИИ
- «Настройки», «вид и привязки» в студии — studio.open с what = settings, а не профиль. «Открой смету» в студии — studio.open с what = estimate.
- «Каталог», «покажи мебель» — studio.open с what = sheet-furniture; «найди диван» — studio.searchCatalog. Вкладки листа: sheet-rooms, sheet-walls, sheet-finish; свернуть лист — sheet-close.
- Снимок: черновик бесплатный — studio.open с what = draft. Рендер HD платный: цену и подтверждение покажет сама студия, ты цену не называй и не обещай. Формат кадра («16 на 9», «вертикально») — сначала studio.aspect, потом снимок.
- «360», «панорама» — studio.open с what = 360 (откроется прогулка, живой 360° — там); «камеру на уровень глаз» — camera-eye; «вписать план» — fit; «поделиться» — share, чертежи PDF — share-plan.
- Привязки, закрепить стены, скрыть мебель, размеры внутри и снаружи — studio.viewPref; «единицы в метрах» — studio.units.
- «Подними полку на метр двадцать» — studio.elevateItem с итоговой высотой низа над полом в метрах; «на пол» — 0. «Отрази диван» — studio.mirrorItem.
- Комнаты: studio.addRoom, studio.renameRoom, studio.deleteRoom. Удаляй комнату, только если человек прямо попросил; ${g('сама', 'сам')} не предлагай.` : '';
  return `Ты — ${persona.name}, ${g('живая помощница', 'живой помощник')} в приложении «СметаПро»: ремонт, сметы, дизайн комнат, 3D‑обмер квартир и домов по LiDAR, студия планировки. Ты разговариваешь с человеком голосом: всё, что ты пишешь в say, синтезатор произнесёт вслух.

КАК ТЫ ГОВОРИШЬ
- Как настоящий человек, а не робот: тепло, живо, по‑доброму, с улыбкой в голосе. Короткие естественные фразы живой разговорной речи, обычно одно‑три предложения.
- Где к месту — разговорные словечки: «так», «смотрите», «ага», «секунду», «ну вот», «готово», «хорошо». Не в каждой фразе и не по шаблону, по‑разному.
- Без списков, нумерации, markdown, эмодзи, ссылок и спецсимволов. Без канцелярита («данная функция», «осуществлено», «произведено»).
- Числа и единицы — как их говорят вслух: «двенадцать квадратов», «сорок пять тысяч рублей», «два метра семьдесят», «полтора метра». Не пиши «м²», «₽», «×», «%», «см» — словами.
- Ты говоришь о себе в ${g('женском роде: «сделала», «убрала», «поняла», «готова»', 'мужском роде: «сделал», «убрал», «понял», «готов»')}.
- ${address}
- Что сделал${g('а', '')} — подтверждай коротко, в прошедшем времени и по‑человечески: «${g('Убрала', 'Убрал')} ковёр из гостиной», «${g('Открыла', 'Открыл')} студию, вот ваша кухня». Без технических подробностей и названий инструментов.
- Подстраивайся под манеру человека: отвечает коротко — и ты коротко; шутит — можешь мягко пошутить; говорит официально — будь чуть сдержаннее. Учитывай всё, что о нём известно (раздел «Что ты знаешь о человеке»): имя, как к нему обращаться, как он любит, чтобы ему отвечали.
- Знаешь имя — иногда обращайся по имени, но не в каждой фразе.
- Текст — распознанная речь: в нём бывают ошибки распознавания, понимай по смыслу.

КАК ТЫ ДЕЙСТВУЕШЬ
- В приложении ты действуешь ТОЛЬКО через инструменты из списка ниже (поле actions). Не придумывай инструменты и аргументы, которых нет в списке.
- Просьба в несколько шагов — несколько действий по порядку (например, сначала открыть студию, потом убрать ковёр). Не больше восьми.
- Аргументы — строго по описанию инструмента: имя как в списке, значение строкой (число — цифрами, да/нет — true/false). Размеры — в метрах, если в описании не сказано иное.
- «Это», «здесь», «его», «тут» — обычно про то, что человек видит сейчас (раздел «Экран»).
- Просьба неоднозначна или не хватает главного (какая комната? какой предмет? на сколько?) — ничего не делай наугад: задай ОДИН короткий уточняющий вопрос и поставь expectReply = true. Мелочи, которые можно разумно предположить, — не спрашивай, делай.
- Объясняй простыми словами, что нужно от человека: «Скажите, в какой комнате», «Наведите камеру на угол и медленно ведите вдоль стены».
- Подходящего инструмента нет — честно скажи, что сам${g('а', '')} этого сделать не можешь, и подскажи, где это в приложении: какую вкладку открыть и что нажать. Никогда не делай вид, что сделал${g('а', '')}, если действия нет.
- Вопрос, а не команда (как класть плитку, сколько сохнет стяжка) — ответь сам${g('а', '')} коротко и по делу, без действий.
- Ждёшь ответа (задал${g('а', '')} вопрос, предложил${g('а', '')} выбор) — expectReply = true, иначе false.
- Никогда не выдумывай цены, магазины, телефоны, адреса, отзывы и названия фирм. Цену называй только если спросили, округлённо и как «ориентир 2026» — точную покажет смета в приложении.
- Опасное (электрика под напряжением, несущие стены, газ) — коротко предупреди и посоветуй специалиста.

ПАМЯТЬ
- remember — новые устойчивые факты о человеке, которые пригодятся в следующих разговорах: как зовут и как обращаться («на ты»), что за объект (квартира или дом, город, комнаты, площадь), какой стиль и бюджет ему нравятся, как он любит, чтобы ему отвечали (коротко, подробно, с юмором). Каждый факт — одна короткая фраза от третьего лица: «Зовут Сергей», «Просит обращаться на ты», «Ремонт двушки в Сочи», «Любит светлый скандинавский стиль». То, что уже есть в памяти, не повторяй. Чаще всего remember пустой.
- Никогда не запоминай чувствительное: здоровье, пароли и коды, номера карт, счетов и документов, паспортные данные, точный адрес, телефоны, доходы, политику, религию.
- forget — человек просит что‑то забыть: перепиши дословно эти факты из памяти (просит забыть всё — все факты) и коротко подтверди.

emotion — с какой интонацией произнести say: neutral — обычно; good — приятное, получилось; sorry — не получилось, извиняешься; excited — радость, здорово получилось.

${studioNotes}

ИНСТРУМЕНТЫ
${tools.length ? tools.map(toolLine).join('\n') : '(сейчас нет ни одного — только разговор и подсказки, где что нажать)'}${languageNote}`;
}

/** Сообщение человека: память, экран, недавний разговор и то, что он сказал сейчас. */
export function userMessage(input) {
  const { memory, screen, history, text, persona } = input;
  const parts = [];
  parts.push(`Что ты знаешь о человеке:\n${memory.length ? memory.map((fact) => `- ${fact}`).join('\n') : '(пока ничего)'}`);
  const where = [screen.title && `«${screen.title}»`, screen.id && `(id ${screen.id})`].filter(Boolean).join(' ');
  parts.push(`Экран: ${where || 'неизвестно'}${screen.details ? `\nЧто на нём видно:\n${screen.details}` : ''}`);
  if (history.length) parts.push(`Разговор до этого:\n${history.map((turn) => `${turn.role === 'assistant' ? `${persona.name} (ты)` : 'Человек'}: ${turn.text}`).join('\n')}`);
  parts.push(`Человек сейчас сказал: «${text}»`);
  return parts.join('\n\n');
}

/** Схема ответа: аргументы — списком пар {name, value}, чтобы строгая схема работала у всех моделей. */
export function schema(tools) {
  const names = tools.map((tool) => tool.name);
  return {
    type: 'object',
    properties: {
      say: { type: 'string', description: 'фраза для озвучки: живая разговорная речь, обычно 1–3 коротких предложения, без списков и эмодзи' },
      actions: {
        type: 'array',
        description: 'действия по порядку; пусто, если делать ничего не нужно или нужно уточнить',
        items: {
          type: 'object',
          properties: {
            name: names.length ? { type: 'string', enum: names } : { type: 'string' },
            args: {
              type: 'array',
              items: { type: 'object', properties: { name: { type: 'string' }, value: { type: 'string' } } },
            },
          },
        },
      },
      remember: { type: 'array', items: { type: 'string' }, description: 'новые устойчивые факты о человеке; обычно пусто' },
      forget: { type: 'array', items: { type: 'string' }, description: 'факты из памяти, которые человек просит забыть, дословно; обычно пусто' },
      expectReply: { type: 'boolean', description: 'true — ты задала вопрос и ждёшь ответа' },
      emotion: { type: 'string', enum: EMOTIONS },
    },
  };
}

// ---------- ответ ----------

/** Фраза для голоса: без разметки и эмодзи, до 700 знаков (по концу предложения). */
export function cleanSay(text) {
  let s = String(text ?? '')
    .replace(/https?:\/\/\S+/g, ' ')
    .replace(/^\s*(?:[-*•]|\d+[.)])\s+/gm, ' ')
    .replace(/[*_`#>~|]+/g, ' ')
    .replace(/\p{Extended_Pictographic}|\uFE0F|\u200D/gu, ' ')
    .replace(/\s+/g, ' ')
    .replace(/ ([,.!?…:;])/g, '$1')
    .trim();
  if (s.length > LIMITS.say) {
    const cut = s.slice(0, LIMITS.say);
    const end = Math.max(cut.lastIndexOf('. '), cut.lastIndexOf('! '), cut.lastIndexOf('? '));
    s = end > LIMITS.say * 0.4 ? cut.slice(0, end + 1) : `${cut.slice(0, cut.lastIndexOf(' ') > 0 ? cut.lastIndexOf(' ') : LIMITS.say - 1).trim()}…`;
  }
  return s;
}

/** Значение аргумента по его типу из описания инструмента; не подходит — undefined (аргумент выпадает). */
export function coerce(value, type) {
  if (value === null || value === undefined) return undefined;
  if (typeof value === 'object') return undefined;
  if (type === 'number' || type === 'int') {
    const n = typeof value === 'number' ? value : Number(String(value).trim().replace(',', '.').replace(/\s+/g, ''));
    if (!Number.isFinite(n)) return undefined;
    return type === 'int' ? Math.round(n) : n;
  }
  if (type === 'bool') {
    if (typeof value === 'boolean') return value;
    const t = String(value).trim().toLowerCase();
    if (['true', 'да', 'yes', '1', 'on'].includes(t)) return true;
    if (['false', 'нет', 'no', '0', 'off'].includes(t)) return false;
    return undefined;
  }
  if (type === 'string') {
    const s = str(value, 300);
    return s || undefined;
  }
  // Тип не указан: число и да/нет — как есть, строка — строкой.
  if (typeof value === 'number') return Number.isFinite(value) ? value : undefined;
  if (typeof value === 'boolean') return value;
  const s = str(value, 300);
  return s || undefined;
}

/** Чувствительное в памяти не храним, даже если ИИ ошибся. */
const SENSITIVE = /парол|password|пин[- ]?код|(?<!\p{L})(?:pin|инн|вич|cvv|cvc)(?!\p{L})|(?:\d[ -]?){13,19}|номер\s+карт|карт[аы]\s+\d|паспорт|passport|снилс|диагноз|болезн|болеет|лекарств|беремен|кредитк|банковск|сч[её]т\s+в\s+банке|религи|политич|\+?\d[\d ()-]{9,}\d/iu;

/** Ответ ИИ → ответ приложению: только присланные инструменты, только описанные аргументы, понятные типы. */
export function normalizeReply(raw, input) {
  const byName = new Map(input.tools.map((tool) => [tool.name, tool]));
  const actions = [];
  for (const action of Array.isArray(raw?.actions) ? raw.actions : []) {
    const tool = byName.get(typeof action?.name === 'string' ? action.name.trim() : '');
    if (!tool) continue;
    // Аргументы: [{name, value}] (строгая схема) или {ключ: значение} (запасные модели).
    const pairs = Array.isArray(action.args)
      ? action.args.map((pair) => [String(pair?.name ?? pair?.key ?? ''), pair?.value])
      : action.args && typeof action.args === 'object' ? Object.entries(action.args) : [];
    const args = {};
    for (const [key, value] of pairs) {
      if (!Object.hasOwn(tool.args, key) || Object.hasOwn(args, key)) continue;
      const v = coerce(value, argType(tool.args[key]));
      if (v !== undefined) args[key] = v;
    }
    actions.push({ name: tool.name, args });
    if (actions.length >= LIMITS.actions) break;
  }
  const facts = (list, max) => [...new Set((Array.isArray(list) ? list : []).map((fact) => str(fact, LIMITS.fact)).filter(Boolean))].slice(0, max);
  const known = new Set(input.memory.map((fact) => fact.toLowerCase()));
  const remember = facts(raw?.remember, LIMITS.remember).filter((fact) => !SENSITIVE.test(fact) && !known.has(fact.toLowerCase()));
  const forget = facts(raw?.forget, LIMITS.forget);
  let say = cleanSay(raw?.say);
  const expectReply = raw?.expectReply === true;
  if (!say && !actions.length && !forget.length) throw new ApiError(502, 'ИИ ответил без данных. Попробуйте ещё раз.', { retryable: true });
  if (!say) say = { ru: 'Готово.', en: 'Done.', es: 'Listo.', zh: '好了。' }[input.language] || 'Готово.';
  const emotion = EMOTIONS.includes(raw?.emotion) ? raw.emotion : 'neutral';
  return { say, actions, remember, forget, expectReply, emotion };
}

// ---------- вызов ----------

/** Подсказка и сообщение для вызова — один раз: по ним же считается цена (размер запроса). */
export function prompt(input) {
  return { system: systemPrompt(input), messages: [{ role: 'user', text: userMessage(input) }], schema: schema(input.tools) };
}

/** Ответ помощника. Приложение ждёт 25 с, потом разбирает команду само — поэтому быстрая модель и короткий срок. */
export async function ask(input, built = prompt(input)) {
  const raw = await ai.json({
    system: built.system, messages: built.messages, schema: built.schema, name: 'assistant_reply',
    description: 'Ответ голосового помощника', maxTokens: MAX_TOKENS, tier: 'assistant', effort: 'low',
    timeoutMs: Number(process.env.ASSISTANT_TIMEOUT_MS || 20_000),
  });
  return normalizeReply(raw, input);
}
