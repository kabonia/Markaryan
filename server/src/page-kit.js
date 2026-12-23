// Общее у страниц, которые открываются в браузере без приложения (запрос цен, ссылка на объект, поддержка, политика,
// оплата): один вид — одна колонка, крупные поля, день и вечер по настройке телефона — и язык страницы. Слова — у самих
// страниц; здесь только имя приложения, деньги, числа и даты.
export const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

// ---------- язык ----------

/** Языки приложения — так, как их называют сами читающие. */
export const LANGUAGES = { ru: 'Русский', en: 'English', es: 'Español', zh: '中文' };
/** Имя приложения на каждом языке (InfoPlist.xcstrings). */
export const APP = { ru: 'СтройПлан 3D', en: 'BuildPlan 3D', es: 'PlanObra 3D', zh: '建筑规划 3D' };
const LOCALE = { ru: 'ru-RU', en: 'en-US', es: 'es-ES', zh: 'zh-CN' };
const known = (value) => (Object.hasOwn(LANGUAGES, String(value)) ? String(value) : null);

/** Язык приложения из заголовка X-App-Language («zh-Hans» → zh): незнакомый — английский, не сказано — null. */
export function languageOf(value) {
  const code = String(value ?? '').trim().toLowerCase().split(/[-_;,]/)[0];
  return code ? known(code) ?? 'en' : null;
}
/** Язык телефона: первый знакомый из Accept-Language; ни одного — английский, не сказано — русский. */
export function browserLanguage(req) {
  const header = String(req?.headers?.['accept-language'] || '').trim();
  if (!header || header === '*') return 'ru';
  return header.toLowerCase().split(',').map((part) => known(part.trim().split(/[-_;]/)[0])).find(Boolean) ?? 'en';
}

const YEAR = 31_536_000;
/**
 * На каком языке показать страницу и cookie, если человек сейчас выбрал его сам: выбор (?lang= или раньше) → язык, на
 * котором ссылку сделали (`own`), → язык телефона.
 */
export function pageLanguage(req, url, own) {
  const asked = known(url?.searchParams?.get('lang'));
  const kept = known(/(?:^|;\s*)lang=([a-z]{2})(?:;|$)/.exec(String(req?.headers?.cookie || ''))?.[1]);
  return { lang: asked ?? kept ?? known(own) ?? browserLanguage(req), headers: asked ? { 'Set-Cookie': `lang=${asked}; Path=/; Max-Age=${YEAR}; SameSite=Lax` } : {} };
}

// ---------- числа, деньги, даты ----------

export const number = (lang, v) => Number(v).toLocaleString(LOCALE[lang], { maximumFractionDigits: 3 });
export const money = (lang, v) => Math.round(v).toLocaleString(LOCALE[lang], { style: 'currency', currency: 'RUB', currencyDisplay: 'narrowSymbol', maximumFractionDigits: 0 });
/** «23 декабря» или с годом — «23 декабря 2026»; «г.» после года не пишем: дата бывает и в конце предложения. */
export function day(lang, iso, year = false) {
  const date = new Date(iso);
  const text = Number.isNaN(date.getTime()) ? '' : date.toLocaleDateString(LOCALE[lang], { day: 'numeric', month: 'long', ...(year ? { year: 'numeric' } : {}), timeZone: 'Europe/Moscow' });
  return text.replace(/\s*г\.$/, '');
}
const rules = Object.fromEntries(Object.entries(LOCALE).map(([lang, locale]) => [lang, new Intl.PluralRules(locale)]));
/** «3 работы»: формы — { one, few, many, other }, `%s` — число. */
export const count = (lang, n, forms) => (forms[rules[lang].select(n)] ?? forms.other ?? forms.many).replace('%s', number(lang, n));

// ---------- вид ----------

const STYLE = `<style>
:root{--page:#ECECE9;--card:#fff;--calm:#F3F3F0;--ink:#17181A;--muted:#55585D;--line:rgba(0,0,0,.1);--edge:rgba(0,0,0,.3);--bad:#C22F2F;--good:#1E7443;--tint:#FFF0B8;color-scheme:light}
@media (prefers-color-scheme:dark){:root{--page:#17181A;--card:#26282B;--calm:#303236;--ink:#F5F5F2;--muted:#ABAEB3;--line:rgba(255,255,255,.11);--edge:rgba(255,255,255,.32);--bad:#FF7A6B;--good:#4CC38A;--tint:#3A3420;color-scheme:dark}}
*{box-sizing:border-box}body{margin:0;background:var(--page);color:var(--ink);font:17px/1.42 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;-webkit-text-size-adjust:100%}
main{max-width:720px;margin:0 auto;padding:18px 16px calc(40px + env(safe-area-inset-bottom));display:grid;gap:14px}main>*{min-width:0}
.top{background:#1F2124;color:#fff;border-radius:18px;padding:18px 18px 16px}.top small{display:block;font-size:15px;font-weight:600;color:#FFC400}
h1{margin:4px 0 6px;font-size:27px;line-height:1.12;font-weight:900;letter-spacing:-.03em;overflow-wrap:anywhere}.top p{margin:0;color:#D0D2D5;font-size:15px}
h2{margin:10px 2px -4px;font-size:21px;line-height:1.2;font-weight:900;letter-spacing:-.02em}
.card{background:var(--card);border-radius:18px;padding:16px;min-width:0}.card>:first-child{margin-top:0}.card>:last-child{margin-bottom:0}p{margin:0 0 10px}
.muted{color:var(--muted);font-size:15px}.note{background:var(--tint)}.bad{box-shadow:inset 0 0 0 2px var(--bad)}.bad b{color:var(--bad)}.good{color:var(--good);font-weight:800}
.row{display:flex;flex-wrap:wrap;gap:8px 12px;align-items:center;padding:12px 0;border-bottom:1px solid var(--line)}.row:first-child{padding-top:0}.row:last-child{border:0;padding-bottom:0}
.name{flex:1 1 150px;min-width:0;overflow-wrap:break-word;hyphens:auto;font-weight:600}.name span{display:block;color:var(--muted);font-size:15px;font-weight:400}
input,textarea{font:inherit;color:var(--ink);background:var(--card);border:1.5px solid var(--edge);border-radius:12px;padding:12px;width:100%;min-height:52px;appearance:none}
input:focus-visible,textarea:focus-visible,button:focus-visible,a:focus-visible,summary:focus-visible{outline:3px solid #FFC400;outline-offset:2px}[aria-invalid=true]{border-color:var(--bad);border-width:2px}
.price{width:122px;flex:none;margin-left:auto;text-align:right}.fields{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:12px}label{display:block;font-size:15px;color:var(--muted)}label.name{font-size:17px;color:var(--ink)}
label input,label textarea{margin-top:4px;font-size:17px}.hint{display:block;margin-top:6px}.row:has(+.sum){border:0}.card>.sum{position:sticky;bottom:0;display:flex;justify-content:space-between;align-items:baseline;gap:12px;background:var(--card);margin:0 -16px -16px;padding:12px 16px 14px;border-top:2px solid var(--ink);border-radius:0 0 18px 18px;font-weight:800}
.total{font-size:27px;font-weight:900;letter-spacing:-.03em}.chips{display:flex;flex-wrap:wrap;gap:8px}.chip{position:relative;font-size:16px;color:var(--ink)}
.chip input{position:absolute;inset:0;opacity:0;min-height:0;margin:0}.chip span{display:block;border-radius:12px;padding:11px 14px;background:var(--calm);font-weight:600}.chip input:checked+span{background:#FFC400;color:#17181A}.chip input:focus-visible+span{outline:3px solid #FFC400;outline-offset:2px}
.pick{display:flex;gap:12px;align-items:center;padding:14px;border-radius:14px;box-shadow:inset 0 0 0 1.5px var(--edge);color:var(--ink);font-size:17px;cursor:pointer}.pick input{appearance:auto;accent-color:#17181A;width:22px;min-height:22px;height:22px;margin:0;flex:none}.pick>b{white-space:nowrap}.pick:has(input:checked){background:var(--tint);box-shadow:inset 0 0 0 2px #FFC400}
.check{display:flex;gap:10px;align-items:flex-start;color:var(--ink);font-size:16px}.check input{appearance:auto;accent-color:#FFC400;width:24px;min-height:24px;height:24px;margin:0;flex:none}
button,.button{display:flex;align-items:center;justify-content:center;width:100%;min-height:60px;padding:10px 16px;border:0;border-radius:14px;background:#FFC400;color:#17181A;font:800 19px/1.2 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;text-align:center;text-decoration:none;cursor:pointer}
.second{background:var(--card);color:var(--ink);box-shadow:inset 0 0 0 1.5px var(--edge);min-height:56px;font-size:18px}.quiet{background:none;color:var(--muted);min-height:48px;font-size:16px;font-weight:600;text-decoration:underline}button[disabled]{background:var(--calm);color:var(--muted)}[hidden]{display:none!important}
details{border-bottom:1px solid var(--line)}details:last-of-type{border:0}summary{cursor:pointer;padding:14px 0;font-weight:700}details p{padding-bottom:4px}
.lines p{margin:0 0 8px;overflow-wrap:anywhere}main>img{display:block;width:100%;height:auto;border-radius:18px;background:var(--calm)}.text h2{margin:24px 0 6px;font-size:19px}.text>h2:first-child{margin-top:0}a{color:inherit}footer{color:var(--muted);font-size:15px;text-align:center;overflow-wrap:anywhere}.langs{display:flex;flex-wrap:wrap;justify-content:center;gap:0 4px;margin-top:4px}.langs>*{padding:12px 8px}.langs b{color:var(--ink)}
</style>`;

/** Поле формы: подпись, подсказка под ней, введённое раньше, отметка об ошибке (`wrong` — имя поля, которое поправить). */
export function field(name, label, attributes, { values = {}, wrong = '', hint = '' } = {}) {
  const invalid = wrong === name ? ' aria-invalid="true" autofocus' : '';
  return `<label>${esc(label)}<input name="${name}" value="${esc(values[name] ?? '')}"${invalid} ${attributes}>${hint ? `<span class="hint">${esc(hint)}</span>` : ''}</label>`;
}

/**
 * Страница целиком. `address` — что открыть при обновлении и «Назад»: страница, полученная отправкой формы, не спросит
 * «отправить ещё раз?». `langs` — из каких языков выбирать внизу (false — выбора нет: страницу по адресу не открыть).
 * `found` — страницу можно найти поиском (поддержка, политика); остальные — только по ссылке.
 */
export function shell({ lang = 'ru', title, over, heading, under = '', body, foot = '', script = '', address = '', langs = Object.keys(LANGUAGES), found = false, head = '' }) {
  const choice = (langs || []).map((code) => (code === lang ? `<b lang="${code}" aria-current="true">${LANGUAGES[code]}</b>` : `<a lang="${code}" hreflang="${code}" href="${address.split('?')[0]}?lang=${code}" rel="nofollow">${LANGUAGES[code]}</a>`)).join('');
  const code = `${address ? `history.replaceState(null,'','${address}');` : ''}${script}`;
  return `<!doctype html><html lang="${lang === 'zh' ? 'zh-Hans' : lang}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
${found ? '' : '<meta name="robots" content="noindex">'}<meta name="format-detection" content="telephone=no"><link rel="icon" href="data:,"><title>${esc(title)}</title>${head}${STYLE}</head><body><main>
<header class="top"><small>${esc(over ?? APP[lang])}</small><h1>${esc(heading)}</h1>${under ? `<p>${esc(under)}</p>` : ''}</header>
${body}
<footer>${foot}${choice ? `<nav class="langs" aria-label="${LANGUAGES[lang]}">${choice}</nav>` : ''}</footer></main>${code ? `<script>${code}</script>` : ''}</body></html>`;
}
