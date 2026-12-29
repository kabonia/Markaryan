// «Отправить подрядчику ссылкой»: приложение публикует сводку объекта (текст + до 4 картинок) —
// подрядчик открывает её в браузере без приложения: /s/<id>. Хранится 30 дней в DATA_DIR/shares/<id>/.
// Лимиты: 20 ссылок в сутки на установку, текст до 20 000 знаков, картинки JPEG до 1,5 МБ.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError, dayOf } from './util.js';
import { limiter } from './guard.js';
import { day, esc, shell } from './page-kit.js';
import { folderLinks, linkMeta, seenScript } from './link-kit.js';

const DAYS = 30;
const dir = () => path.join(config.dataDir, 'shares');
/** Ссылки этого вида для «Кто видит объект» (links.js). */
export const links = folderLinks({ dir, file: 'share.json', days: DAYS });
const recent = limiter({ max: 20, ms: 86_400_000 });

/**
 * `object` — номер объекта, о котором ссылка; `lang` — язык приложения хозяина: на нём откроется страница;
 * `body.to` — кому: имя мастера или «contractor»; `body.until` — день, когда ссылка закроется сама (раньше общего срока).
 */
export function create(installId, body, { object, lang } = {}) {
  if (recent.full(installId)) throw new ApiError(429, 'Сегодня уже 20 ссылок — попробуйте завтра.');
  const title = String(body?.title ?? '').trim().slice(0, 120) || 'Объект';
  const text = String(body?.text ?? '').trim().slice(0, 20_000);
  if (!text) throw new ApiError(400, 'Нечего отправлять.');
  const images = (Array.isArray(body?.images) ? body.images : []).slice(0, 4).map((b64) => Buffer.from(String(b64), 'base64'))
    .filter((b) => b.length > 100 && b.length <= 1_500_000 && b[0] === 0xff && b[1] === 0xd8);
  const closesAt = dayOf(body?.until);
  const id = crypto.randomBytes(9).toString('base64url');
  const folder = path.join(dir(), id);
  fs.mkdirSync(folder, { recursive: true });
  images.forEach((b, i) => fs.writeFileSync(path.join(folder, `${i}.jpg`), b));
  fs.writeFileSync(path.join(folder, 'share.json'), JSON.stringify({ title, text, images: images.length, createdAt: new Date().toISOString(), ...linkMeta(installId, { object, to: body?.to }), ...(closesAt ? { closesAt } : {}), ...(lang ? { lang } : {}) }));
  recent.add(installId);
  const base = (process.env.PUBLIC_URL || '').replace(/\/$/, '');
  return { id, url: `${base}/s/${id}`, days: DAYS, until: links.until(links.raw(id)) };
}

export function image(id, index) {
  if (!links.alive(id) || !/^[0-3]$/.test(String(index))) return null;
  const file = path.join(dir(), id, `${index}.jpg`);
  return fs.existsSync(file) ? fs.readFileSync(file) : null;
}

/** Язык ссылки — тот, на котором хозяин её сделал (ссылки прежних версий — русские); ссылки нет — null. */
export const languageOf = (id) => { const share = links.alive(id); return share && (share.lang ?? 'ru'); };

const WORDS = {
  ru: { object: 'Объект', made: 'Подготовлено %s в приложении СтройПлан 3D. Ссылка открывается до %s.', by: 'Подготовил' },
  en: { object: 'Project', made: 'Prepared on %s in the BuildPlan 3D app. The link works until %s.', by: 'Prepared by' },
  es: { object: 'Proyecto', made: 'Preparado el %s con la app PlanObra 3D. El enlace funciona hasta el %s.', by: 'Preparado por' },
  zh: { object: '项目', made: '由“建筑规划 3D”应用于 %s 生成。链接有效期至 %s。', by: '制作人' },
};
/** Разделы, которые приложение пишет в текст заглавными по‑русски при любом языке (ContractorKit.swift). */
const SECTIONS = {
  КОМНАТЫ: ['Комнаты', 'Rooms', 'Habitaciones', '房间'], МАТЕРИАЛЫ: ['Материалы', 'Materials', 'Materiales', '材料'], ЭТАПЫ: ['Этапы', 'Stages', 'Etapas', '阶段'],
  ГРАФИК: ['График', 'Schedule', 'Calendario', '进度'], ЗАДАЧИ: ['Задачи', 'Tasks', 'Tareas', '任务'], ЗАМЕЧАНИЯ: ['Замечания', 'Issues', 'Observaciones', '问题'],
  БЮДЖЕТ: ['Бюджет', 'Budget', 'Presupuesto', '预算'], 'ПЛАТЕЖИ ПО ДОГОВОРУ': ['Платежи по договору', 'Contract payments', 'Pagos del contrato', '合同付款'],
  СМЕТЫ: ['Сметы', 'Estimates', 'Presupuestos', '工程估算'], РАСЧЁТЫ: ['Расчёты', 'Calculations', 'Cálculos', '计算'], ВИЗУАЛИЗАЦИИ: ['Визуализации', 'Visualizations', 'Visualizaciones', '效果图'],
  'МАКЕТЫ ДОМА СНАРУЖИ': ['Макеты дома снаружи', 'House exterior models', 'Maquetas exteriores de casas', '房屋外观模型'],
  '3D‑МОДЕЛИ ПРЕДМЕТОВ И УЧАСТКА': ['3D‑модели предметов и участка', '3D models of objects and yard', 'Modelos 3D de objetos y terreno', '物品与场地 3D 模型'],
};
/** Заголовок раздела: известный — или строка заглавными (первая либо после пустой), под которой что‑то есть. */
const isHeading = (lines, i) => Object.hasOwn(SECTIONS, lines[i])
  || (!lines[i - 1] && Boolean(lines[i + 1]) && lines[i].length <= 80 && lines[i] === lines[i].toUpperCase() && lines[i] !== lines[i].toLowerCase());

export function page(id, lang = 'ru') {
  const share = links.alive(id);
  if (!share) return null;
  const T = WORDS[lang] ?? WORDS.ru, at = Object.keys(WORDS).indexOf(lang);
  const lines = share.text.split('\n').map((l) => l.trim());
  if (lines[0] === share.title.toUpperCase()) lines.shift(); // название уже в шапке
  // Заголовок и пустая строка открывают новую карточку; ссылки в тексте — нажимаются.
  let body = '', card = [];
  const close = () => { if (card.length) body += `<div class="card lines">${card.join('')}</div>`; card = []; };
  for (const [i, line] of lines.entries()) {
    if (!line) close();
    else if (isHeading(lines, i)) { close(); body += `<h2>${esc(SECTIONS[line]?.[at] ?? line)}</h2>`; } else {
      card.push(`<p>${esc(line.replace(/^Подготовил: /, `${T.by}: `)).replace(/(https?:\/\/[^\s<]+)/g, '<a href="$1" rel="nofollow noopener">$1</a>')}</p>`);
    }
  }
  close();
  const picture = (i) => `/s/${id}/${i}.jpg`, site = (process.env.PUBLIC_URL || '').replace(/\/$/, '');
  const pictures = Array.from({ length: share.images }, (_, i) => `<img src="${picture(i)}" alt="" loading="${i ? 'lazy' : 'eager'}">`).join('');
  const until = links.until(share);
  // Название и картинка в сообщении мессенджера: ему нужен полный адрес.
  const head = `<meta property="og:title" content="${esc(share.title)}">${share.images && site ? `<meta property="og:image" content="${esc(site + picture(0))}">` : ''}`;
  return shell({ lang, title: share.title, over: T.object, heading: share.title, head, body: pictures + body,
    foot: esc(T.made.replace('%s', day(lang, share.createdAt, true)).replace('%s', day(lang, until))) + seenScript(`/s/${id}`) });
}

/** Просроченные ссылки (старше DAYS) удаляются с диска — раньше они только переставали открываться. */
export function cleanup(now = Date.now()) {
  let removed = 0;
  let names = [];
  try { names = fs.readdirSync(dir()); } catch { return 0; }
  for (const id of names) {
    const folder = path.join(dir(), id);
    let created = 0;
    try { created = Date.parse(JSON.parse(fs.readFileSync(path.join(folder, 'share.json'), 'utf8')).createdAt); } catch {
      try { created = fs.statSync(folder).mtimeMs; } catch { continue; }
    }
    if (!(now - created <= DAYS * 86_400_000)) { fs.rmSync(folder, { recursive: true, force: true }); removed += 1; }
  }
  return removed;
}
