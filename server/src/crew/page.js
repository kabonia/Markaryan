// Страница мастера целиком: вид (page.css), скрипт (client.js) и общий рисовальщик (view.js) — в одном ответе, чтобы на
// плохой связи хватило одного запроса. Скрипт и стили разрешены только эти, по их отпечаткам: чужой код на странице
// не запустится, даже если попадёт в текст.
import fs from 'node:fs';
import crypto from 'node:crypto';
import { TEXTS, browserLanguage } from './texts.js';
import { LANGS, words } from './translate.js';
import { crewView } from './view.js';

const read = (name) => fs.readFileSync(new URL(name, import.meta.url), 'utf8');
const esc = (value) => String(value ?? '').replace(/[&<>"'`]/g, (c) => `&#${c.charCodeAt(0)};`);
const hash = (text) => `'sha256-${crypto.createHash('sha256').update(text).digest('base64')}'`;
/** Данные внутри страницы: «<» не закроет тег, а переводы строк U+2028 не сломают старый браузер. */
const data = (value) => JSON.stringify(value).replace(/</g, '\\u003c').replace(/\u2028/g, '\\u2028').replace(/\u2029/g, '\\u2029');

/** Старые браузеры не знают переменных CSS: перед каждым таким свойством — то же с обычным дневным цветом. */
function withPlainColors(css) {
  const day = Object.fromEntries([.../:root\{([^}]*)\}/.exec(css)[1].matchAll(/(--[a-z]+):([^;]+)/g)].map((m) => [m[1], m[2]]));
  return css.replace(/([a-z-]+):([^;{}]*var\([^;{}]*)/g, (all, name, value) => (name.startsWith('--') ? all : `${name}:${value.replace(/var\((--[a-z]+)\)/g, (_, key) => day[key])};${all}`));
}
const CSS = withPlainColors(read('./page.css').replace(/\/\*[\s\S]*?\*\//g, '').replace(/\n+/g, '')).trim();
// Комментарии и отступы телефону не нужны.
const plain = (code) => code.replace(/^\s*\/\*[\s\S]*?\*\/\s*$/gm, '').replace(/^\s*\/\/.*$/gm, '').replace(/^\s+/gm, '');
const SCRIPT = `${plain(crewView.toString())}\n${plain(read('./client.js'))}`;

const POLICY = [
  "default-src 'none'", `script-src ${hash(SCRIPT)}`, `style-src ${hash(CSS)}`, "img-src 'self' data: blob:", "connect-src 'self'",
  "base-uri 'none'", "form-action 'none'", "frame-ancestors 'none'",
].join('; ');

export function headers() {
  return {
    'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store', 'Content-Security-Policy': POLICY,
    'X-Content-Type-Options': 'nosniff', 'X-Frame-Options': 'DENY', 'Referrer-Policy': 'no-referrer', 'X-Robots-Tag': 'noindex, nofollow, noarchive',
    'Cross-Origin-Opener-Policy': 'same-origin', 'Cross-Origin-Resource-Policy': 'same-origin',
    'Permissions-Policy': 'geolocation=(), microphone=(), payment=(), usb=()',
  };
}

const ICONS = {
  globe: '<circle cx="12" cy="12" r="8.6"/><path d="M3.4 12h17.2M12 3.4c3 3 3 14.2 0 17.2M12 3.4c-3 3-3 14.2 0 17.2"/>',
  camera: '<path d="M4 8h3.2L9 5h6l1.8 3H20a1 1 0 0 1 1 1v9a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V9a1 1 0 0 1 1-1z"/><circle cx="12" cy="13.2" r="3.4"/>',
  gallery: '<rect x="3" y="4.5" width="18" height="15" rx="2"/><path d="M3.5 16l5-5 4.5 4.5 2.5-2.5 5 5"/><circle cx="15.8" cy="8.8" r="1.3"/>',
  check: '<path d="M4.5 12.5l5 5L19.5 7"/>', twice: '<path d="M2.5 12.5l4.5 4.5L16 8M11 16l1 1 9-9"/>',
  pen: '<path d="M4 20l1-4.2L16.2 4.6l3.2 3.2L8.2 19z"/>', clock: '<circle cx="12" cy="12" r="8.6"/><path d="M12 7.2V12l3.2 2"/>',
  alert: '<path d="M12 4l9 16H3z"/><path d="M12 10v4.2M12 17v.4"/>', message: '<path d="M4 5h16v11.5H9.5L5 20v-3.5H4z"/>',
  ruler: '<path d="M3 8h18v8H3zM7 8v3M11 8v4M15 8v3M19 8v4"/>', back: '<path d="M15 5l-7 7 7 7"/>', close: '<path d="M6 6l12 12M18 6L6 18"/>',
};
const SPRITE = `<svg width="0" height="0" hidden><defs>${Object.entries(ICONS).map(([name, shape]) => `<symbol id="i-${name}" viewBox="0 0 24 24">${shape}</symbol>`).join('')}</defs></svg>`;
const icon = (name) => `<svg class="i" aria-hidden="true"><use xlink:href="#i-${name}"></use></svg>`;

const head = (lang, title, more = '') => `<!doctype html><html lang="${lang === 'zh' ? 'zh-Hans' : lang}" class="nojs"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><meta name="robots" content="noindex,nofollow,noarchive"><meta name="referrer" content="no-referrer">
<meta name="format-detection" content="telephone=no"><meta name="color-scheme" content="light dark"><meta name="theme-color" content="#ECECE9" media="(prefers-color-scheme:light)"><meta name="theme-color" content="#17181A" media="(prefers-color-scheme:dark)">
<title>${esc(title)}</title>${more}<style>${CSS}</style></head><body>${SPRITE}`;

/** `base` — адрес страницы, `state` — crew.js (stateOf). */
export function page(base, state, now = Date.now()) {
  const T = words(state.lang, state.base);
  const day = new Date(now).toISOString().slice(0, 10);
  const letter = [...state.name][0] || '';
  const about = T.cardText.replace('%s', state.name);
  return `${head(state.lang, state.title, `<meta property="og:title" content="${esc(state.title)}"><meta property="og:description" content="${esc(about)}">`)}
<main id="page"><p id="preview" class="note" hidden></p>
<header class="top"><span class="tile" aria-hidden="true">${esc(letter.toUpperCase())}</span><div><p class="you">${esc(T.you).replace('%s', esc(state.name))}</p><h1>${esc(state.title)}</h1></div></header>
<details class="lang need"><summary>${icon('globe')}${esc(T.language)}: ${esc(LANGS[state.lang] || state.lang)}</summary><div>${Object.entries(LANGS).map(([code, name]) => `<button type="button" class="pill${code === state.lang ? ' on' : ''}" data-act="lang" data-id="${code}" lang="${code}">${esc(name)}</button>`).join('')}</div><p id="langsay" class="small" aria-live="polite"></p></details>
<p id="old" class="note">${esc(T.oldBrowser)}</p><div id="queue" aria-live="polite"></div><div id="view">${crewView(state, T, base, day, {})}</div></main>
<main id="compose" hidden></main>
<nav id="nav" hidden><div><button type="button" class="btn main" data-act="report">${icon('camera')}<span>${esc(T.sendPhotos)}</span></button><button type="button" class="btn" data-act="write">${icon('pen')}<span>${esc(T.write)}</span></button></div></nav>
<div id="toast" class="toast" role="status" hidden></div>
<div id="zoom" class="zoom" hidden><img id="zoomed" alt="" data-act="unzoom"><button type="button" data-act="unzoom" aria-label="${esc(T.close)}">${icon('close')}</button></div>
<script type="application/json" id="state">${data({ ...state, day })}</script><script type="application/json" id="words">${data(T)}</script>
<script>${SCRIPT}</script></body></html>`;
}

/** Ссылку закрыли, срок вышел или адрес неверный — для мастера это одно и то же: попросить новую. */
export function closedPage(accept) {
  const lang = browserLanguage(accept);
  const T = TEXTS[lang];
  return `${head(lang, T.closedTitle)}<main class="closed"><span class="tile">${icon('alert')}</span><h1>${esc(T.closedTitle)}</h1><p>${esc(T.closedText)}</p></main></body></html>`;
}
