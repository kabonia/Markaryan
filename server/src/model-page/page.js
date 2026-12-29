// Страница ссылки на 3D‑модель (/m/<ключ>): модель сразу видна и вертится в любом браузере, размеры — в метрах,
// «Поставить в комнате» на iPhone и Android, «Скачать». Ничего не грузит с других сайтов.
import fs from 'node:fs';
import crypto from 'node:crypto';
import { APP, MODEL, day, number } from './texts.js';
import { esc, inline } from './kit.js';

const read = (name) => fs.readFileSync(new URL(name, import.meta.url), 'utf8');
export const CSS = read('./page.css').trim();
const CODE = `${read('./viewer.js')}\n${read('./client.js')}`;
/** Адрес просмотрщика меняется вместе с кодом — браузер хранит его у себя и не спрашивает заново. */
export const SCRIPT = `/m/viewer-${crypto.createHash('sha256').update(CODE).digest('hex').slice(0, 12)}.js`;
export const script = (address) => (address === SCRIPT ? CODE : null);

const svg = (body) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${body}</svg>`;
const CUBE = '<path d="M12 2.8 20 7.2v9.6l-8 4.4-8-4.4V7.2z"/><path d="m4.3 7.4 7.7 4.3 7.7-4.3M12 11.7v9.2"/>';
/** Quick Look открывает модель по касанию, только если первым внутри ссылки стоит картинка. */
const CUBE_PICTURE = `data:image/svg+xml,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="#17181A" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">${CUBE}</svg>`)}`;

/** Длина, ширина и высота словами: [{ value, name }]; высоты срезанных стен нет. */
export function numbers(model, t, lang) {
  const { box, size, kind } = model;
  const f = (v) => number(lang, v);
  let plan, tall = null;
  if (box) {
    plan = [box.max[0] - box.min[0], box.max[2] - box.min[2]];
    tall = box.cut ? null : [box.max[1] - box.min[1], t.height];
  } else if (size) { plan = size.slice(0, 2); tall = [size[2], t.height]; } else return [];
  if (size?.[2] && (kind === 'room' || kind === 'home')) tall = [size[2], t.ceiling];
  plan.sort((a, b) => b - a);
  return [{ value: f(plan[0]), name: t.length }, { value: f(plan[1]), name: t.width }, ...(tall && tall[0] > 0 ? [{ value: f(tall[0]), name: tall[1] }] : [])];
}

/**
 * Сама сцена: модель, кнопки над ней и её скрипт — для этой страницы и для предложения заказчику (proposal-page.js). На странице
 * рядом должны быть `#ar`, `#scene` и `#no-ar` — «Поставить в комнате».
 */
export function viewer(model, title, nonce) {
  const { id, lang, kind, poster, glb, box } = model;
  const t = MODEL[lang], home = `/m/${id}`, fixed = kind === 'item';
  const mb = (bytes) => t.size(number(lang, Math.max(0.1, bytes / 1048576), 1));
  const data = {
    title, usdz: true, fixed, poster: Boolean(poster), lid: box?.lid ?? null,
    glb: glb ? { url: `${home}.glb`, bytes: glb, label: `${t.over} · ${mb(glb)}` } : null,
    box: box ? { min: box.min, max: box.max, cut: box.cut, inside: box.inside, values: [0, 1, 2].map((k) => `${number(lang, box.max[k] - box.min[k])} ${t.metres}`) } : null,
    text: Object.fromEntries(['oldPhone', 'oldPicture', 'old', 'weak', 'weakPicture', 'failed', 'again', 'show', 'full', 'back'].map((key) => [key, t[key]])),
  };
  const lid = box?.lid === 'roof' ? t.roof : box?.lid === 'ceiling' ? t.ceiling3D : '';
  const stage = `<section class="stage" id="stage">
${poster ? `<img src="${home}.jpg" alt="${esc(title)}">` : `<div class="blank">${svg(CUBE)}</div>`}
<canvas id="view" role="application" aria-label="${esc(t.view)}"></canvas><svg id="lines" aria-hidden="true"></svg>
<button class="round" id="full" type="button" aria-label="${t.full}" aria-pressed="false" hidden>${svg('<path d="M9 3.5H3.5V9M15 3.5h5.5V9M9 20.5H3.5V15M15 20.5h5.5V15"/>')}</button>
<div class="over"><p class="hint" id="hint" hidden><span class="touch">${t.hintTouch}</span><span class="mouse">${t.hintMouse}</span></p><div class="tools" id="tools" hidden><button id="top" type="button" aria-pressed="false">${t.top}</button>${box ? `<button id="sizes" type="button" aria-pressed="false">${t.sizes}</button>` : ''}${lid ? `<button id="lid" type="button" aria-pressed="false">${lid}</button>` : ''}</div></div>
<div class="load" id="load" role="progressbar" aria-label="${t.loading}" aria-valuemin="0" aria-valuemax="100" hidden><p><span>${t.loading}</span><span id="percent">0%</span></p><div class="ruler"><i></i></div></div>
<div class="notice" id="notice" role="status" hidden><p></p><button type="button"></button></div>
<noscript><div class="notice"><p>${t.noScript}</p></div></noscript>
</section>`;
  const code = `<script type="application/json" id="data" nonce="${nonce}">${inline(data)}</script><script src="${SCRIPT}" nonce="${nonce}"></script>`;
  return { stage, code };
}

/** «Поставить в комнате»: на iPhone — Quick Look, на Android — Scene Viewer. */
export const inRoom = (model) => {
  const t = MODEL[model.lang], place = model.kind === 'home' || model.kind === 'house' ? t.placeHouse : t.place;
  return `<a class="button" id="ar" rel="ar" href="/m/${model.id}.usdz${model.kind === 'item' ? '#allowsContentScaling=0' : ''}" hidden><img src="${CUBE_PICTURE}" alt=""><span>${place}</span></a><a class="button" id="scene" hidden><img src="${CUBE_PICTURE}" alt=""><span>${place}</span></a>`;
};

/**
 * `model`: { id, title, lang, kind, until, size, poster: { width, height } | null, usdz: байт, glb: байт | null, box }, где
 * box — что измерил сервер (glb.js). `base` — адрес сервера: мессенджеры берут картинку только по полному адресу.
 */
export function page(model, { base = '', nonce = '', seen = '' } = {}) {
  const { id, lang, poster, glb, box } = model;
  const t = MODEL[lang];
  const title = model.title || t.untitled;
  const home = `/m/${id}`;
  const mb = (bytes) => t.size(number(lang, Math.max(0.1, bytes / 1048576), 1));
  const sizes = numbers(model, t, lang);
  const spoken = sizes.length ? `${sizes.slice(0, 2).map((n) => n.value).join(' × ')} ${t.metres}` : '';
  const about = [glb ? t.about : t.old, spoken].filter(Boolean).join(' ');
  const file = (title.replace(/[\\/:*?"<>|\u0000-\u001f]+/g, ' ').replace(/\s+/g, ' ').trim() || '3D').slice(0, 80);
  const get = (ext, bytes, hidden) => `<a class="button" id="get-${ext}" href="${home}.${ext}" download="${esc(file)}.${ext}"${hidden ? ' hidden' : ''}>${t.download} <small>${mb(bytes)}</small></a>`;
  const also = (ext, bytes, hidden) => `<span id="also-${ext}"${hidden ? ' hidden' : ''}><a href="${home}.${ext}" download="${esc(file)}.${ext}">${t[ext]}</a> · ${mb(bytes)}</span>`;
  const { stage, code } = viewer(model, title, nonce);
  const notes = [box?.inside ? t.inside : '', box?.cut ? t.cut : ''].filter(Boolean).join(' ');
  return `<!doctype html><html lang="${lang === 'zh' ? 'zh-Hans' : lang}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="robots" content="noindex"><meta name="format-detection" content="telephone=no"><meta name="color-scheme" content="light dark"><link rel="icon" href="data:,"><title>${esc(title)} — ${t.over}</title>
<meta name="description" content="${esc(about)}"><meta property="og:type" content="website"><meta property="og:site_name" content="${APP[lang]}"><meta property="og:title" content="${esc(title)} — ${t.over}"><meta property="og:description" content="${esc(about)}"><meta property="og:url" content="${esc(base)}${home}">
${poster ? `<meta property="og:image" content="${esc(base)}${home}.jpg"><meta property="og:image:type" content="image/jpeg">${poster.width ? `<meta property="og:image:width" content="${poster.width}"><meta property="og:image:height" content="${poster.height}">` : ''}<meta name="twitter:card" content="summary_large_image">` : ''}
<style nonce="${nonce}">${CSS}</style></head><body><main>
${stage}
<section class="info">
<header><small>${t.over}</small><h1>${esc(title)}</h1></header>
${sizes.length ? `<dl class="numbers">${sizes.map((n) => `<div><dt>${n.name}</dt><dd>${n.value}</dd></div>`).join('')}</dl>` : ''}
${notes ? `<p class="muted">${notes}</p>` : ''}
<div class="do">${inRoom(model)}
${glb ? get('glb', glb) + get('usdz', model.usdz, true) : get('usdz', model.usdz)}</div>
<p class="muted" id="no-ar" hidden>${t.noAR}</p>
${glb ? `<p class="muted">${also('usdz', model.usdz)}${also('glb', glb, true)}</p>` : ''}
<footer>${t.until(day(lang, model.until))} ${t.made}${lang === 'zh' ? '' : ' '}${APP[lang]}${lang === 'zh' ? '。' : '.'}</footer>
</section></main>
${code}${seen}</body></html>`;
}
