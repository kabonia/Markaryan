// Страницы запроса цен в браузере мастера, без приложения: сама форма, «отправлено», код из SMS, рейтинг по замерам.
// Только вид: что показать, решает tenders.js. Слова — tender-texts.js, общий вид — page-kit.js. `lang` — язык страницы.
import { APP, count, day, esc, field, money, number, shell } from './page-kit.js';
import { TEXTS, TRADE_KEYS, tradeTitle, unitIn } from './tender-texts.js';

export { esc };
const words = (lang) => TEXTS[lang] ?? TEXTS.ru;
/** Подставить по порядку вместо каждого `%s`. */
const fill = (text, ...values) => text.replace(/%s/g, () => String(values.shift() ?? ''));
export const phoneText = (p) => String(p ?? '').replace(/^\+7(\d{3})(\d{3})(\d{2})(\d{2})$/, '+7 $1 $2‑$3‑$4');
/** Почему не получилось — на языке страницы (`tenderError` в tenders.js); незнакомая ошибка — общими словами. */
export function errorText(lang, error) {
  const text = words(lang).errors[error?.page?.key];
  return text ? fill(text, ...(error.page.args || [])) : words(lang).errors.failed;
}

/**
 * Цена из поля: «1 200,50 ₽» → 1200.5, «12.500» → 12500, «1,200.50» → 1200.5; пусто — null, непонятное — NaN. Два вида
 * разделителей — последний отделяет дробь; один, и после него по три цифры, — тысячи. Этой же функцией считает итог сама
 * страница (её текст уходит в браузер), поэтому сумма у мастера и у заказчика одна.
 */
export function priceOf(value) {
  const s = String(value ?? '').replace(/[\s'’]/g, '').replace(/^₽|(₽|\u0440\u0443\u0431\.?|\u0440\.?|rub)$/i, '');
  if (!s) return null;
  const mixed = /^\d{1,3}([.,])\d{3}(\1\d{3})*(?!\1)[.,]\d+$/.test(s), last = Math.max(s.lastIndexOf('.'), s.lastIndexOf(','));
  const plain = mixed ? `${s.slice(0, last).replace(/[.,]/g, '')}.${s.slice(last + 1)}` : /^[1-9]\d{0,2}([.,]\d{3})+$/.test(s) ? s.replace(/[.,]/g, '') : s.replace(',', '.');
  return /^\d+(\.\d+)?$/.test(plain) ? Number(plain) : NaN;
}

const sheet = (lang, options) => shell({ lang, foot: esc(words(lang).made), ...options });
/** Строка в скрипте страницы. */
const js = (text) => JSON.stringify(text).replace(/</g, '\\u003c');

/** Итог, черновик в браузере мастера (закрыл страницу — цены не пропали) и защита от второго нажатия. */
const formScript = (lang, id, prefilled) => {
  const T = words(lang);
  return `const price=${priceOf.toString()};
const f=document.querySelector('form'),rub=v=>Math.round(v).toLocaleString(document.documentElement.lang,{style:'currency',currency:'RUB',currencyDisplay:'narrowSymbol',maximumFractionDigits:0}),draft='offer:${id}';
function sum(){let s=0;for(const i of f.querySelectorAll('.price')){const v=price(i.value),q=+i.dataset.q,at=document.getElementById('s'+i.id);const line=v>0?v*q:0;s+=line;if(at)at.textContent=line?' · '+rub(line):''}document.getElementById('total').textContent=rub(s)}
const keep=()=>{try{localStorage.setItem(draft,JSON.stringify([...new FormData(f)].filter(([k])=>k!=='key'&&k!=='listed')))}catch{}};
try{if(!${prefilled}){const saved=JSON.parse(localStorage.getItem(draft)||'[]');for(const[k,v]of saved){const e=f.elements[k];if(!e)continue;if(e.length&&!e.tagName){for(const x of e)if(x.value===v)x.checked=true}else if(!e.value)e.value=v}}}catch{}
f.addEventListener('input',()=>{sum();keep()});f.addEventListener('submit',()=>{const b=f.querySelector('button');setTimeout(()=>{b.disabled=true;b.textContent=${js(T.sending)}},0);setTimeout(()=>{b.disabled=false;b.textContent=${js(T.again)}},20000)});
addEventListener('pageshow',e=>{if(e.persisted)location.reload()});sum()`;
};

/** План и фото: крупно открывается касанием. */
function pictures(T, t) {
  const list = Array.isArray(t.pictures) ? t.pictures : [];
  if (!list.length) return '';
  const items = list.map((n, i) => `<a href="/t/${t.id}/p/${Number(n)}" target="_blank" rel="noopener"><img src="/t/${t.id}/p/${Number(n)}" alt="${esc(`${T.pictures} ${i + 1}`)}" loading="lazy" style="display:block;width:100%;aspect-ratio:4/3;object-fit:cover;border-radius:14px"></a>`).join('');
  return `<h2>${esc(T.pictures)}</h2><div style="display:grid;gap:10px;grid-template-columns:repeat(auto-fit,minmax(min(100%,150px),1fr))">${items}</div>`;
}

/**
 * Страница запроса цен. `mine` — предложение этого мастера (форма заполнена им), `values` — введённое в прошлый раз,
 * `error` и `wrong` — что поправить и в каком поле, `extra` — карточка под своим предложением («Подтвердите номер»).
 */
export function offerPage(lang, t, { key, mine = null, values = {}, error = '', wrong = '', checked = [], extra = '', byCall = false }) {
  const T = words(lang), works = count(lang, t.lines.length, T.works), address = `/t/${t.id}`;
  const head = { title: `${t.title} — ${T.request}`, over: `${T.request}${t.city ? ` · ${t.city}` : ''}`, heading: t.title };
  const over = t.stoppedAt ? T.stopped : t.closed ? T.chosen : '';
  const leave = mine ? `<form method="post" action="${address}" onsubmit="return confirm(${esc(js(T.leaveSure))})"><input type="hidden" name="key" value="${esc(key)}"><input type="hidden" name="remove" value="1"><button class="quiet">${esc(T.leave)}</button></form>` : '';
  const sent = mine ? `<div class="card note"><b>${esc(fill(T.yours, day(lang, mine.at), money(lang, mine.total)))}</b><p class="muted">${esc([over ? '' : T.canChange, mine.confirmedAt ? T.phoneOk : ''].filter(Boolean).join(' '))}</p></div>` : '';
  if (over) {
    return sheet(lang, { ...head, address, under: works, body: `<div class="card"><p><b>${esc(over)}</b></p><p class="muted">${esc(T.noMore)}</p></div>${sent}${t.winner === mine?.id ? '' : leave}` });
  }
  const at = { values, wrong };
  const rows = t.lines.map((l) => {
    const invalid = wrong === `p${l.i}` ? ' aria-invalid="true" autofocus' : '', unit = unitIn(lang, l.unit);
    return `<div class="row"><label class="name" for="p${l.i}">${esc(l.name)}<span>${esc(number(lang, l.quantity))} ${esc(unit)}<i id="sp${l.i}" style="font-style:normal"></i></span></label>
<input class="price" id="p${l.i}" name="p${l.i}" value="${esc(values[`p${l.i}`] ?? '')}"${invalid} inputmode="decimal" autocomplete="off" maxlength="16" placeholder="${esc(fill(T.per, unit || T.unit))}" data-q="${Number(l.quantity)}"></div>`;
  }).join('');
  const chips = TRADE_KEYS.map((k) => `<label class="chip"><input type="checkbox" name="trade" value="${k}"${checked.includes(k) ? ' checked' : ''}><span>${esc(tradeTitle(k, lang))}</span></label>`).join('');
  const body = `${error ? `<div class="card bad" role="alert"><b>${esc(error)}</b><p class="muted">${esc(T.kept)}</p></div>` : sent}
${t.about ? `<div class="card">${esc(t.about).replace(/\n/g, '<br>')}</div>` : ''}${pictures(T, t)}
<form method="post" action="${address}" style="display:grid;gap:14px;min-width:0"><input type="hidden" name="key" value="${esc(key)}">
<h2>${esc(T.prices)}</h2><p class="muted" style="margin:0 2px">${esc(T.pricesHint)}</p>
<div class="card">${rows}<div class="sum"><span>${esc(T.total)}</span><span class="total" id="total">${money(lang, 0)}</span></div></div>
<h2>${esc(T.who)}</h2><div class="card fields" style="grid-template-columns:repeat(auto-fit,minmax(min(100%,260px),1fr))">${field('name', T.name, 'required maxlength="80" autocomplete="name"', at)}${field('phone', T.phone, `required maxlength="24" type="tel" inputmode="tel" autocomplete="tel" placeholder="${T.phoneSample}"`, { ...at, hint: T.phoneHint })}${field('company', T.company, 'maxlength="120" autocomplete="organization"', at)}</div>
<h2>${esc(T.terms)}</h2><div class="card"><div class="fields">${field('days', T.days, 'inputmode="numeric" maxlength="12" autocomplete="off"', at)}${field('start', T.start, 'type="date"', at)}${field('warranty', T.warranty, 'inputmode="numeric" maxlength="12" autocomplete="off"', at)}</div>
<label style="margin-top:12px">${esc(T.comment)}<textarea name="comment" rows="3" maxlength="1500">${esc(values.comment ?? '')}</textarea></label></div>
<h2>${esc(T.trades)}</h2><div class="card"><div class="chips">${chips}</div></div>
<div class="card"><label class="check"><input type="checkbox" name="listed" value="1"${values.listed ? ' checked' : ''}><span>${esc(T.listed)}</span></label>
<div class="fields" style="margin-top:10px">${field('free', T.freeFrom, 'type="date"', at)}${field('from', T.priceFrom, 'inputmode="numeric" maxlength="9" autocomplete="off"', at)}${field('per', T.priceUnit, `maxlength="12" placeholder="${lang === 'ru' ? 'м²' : 'm²'}" autocomplete="off"`, at)}</div>
<p class="muted" style="margin-top:10px">${esc(byCall ? T.listedByCall : T.listedByCode)}</p></div>
<button>${esc(mine ? T.sendNew : T.send)}</button></form>
${extra}${mine ? `<a class="quiet button" href="${address}?new=1">${esc(T.another)}</a>
${leave}` : ''}`;
  return sheet(lang, { ...head, address: error ? address : '', under: `${works} · ${T.willCall}`, body, script: formScript(lang, t.id, Boolean(mine || error)) });
}

/** Предложение принято: сумма, кому позвонят и как изменить его потом. */
export function sentPage(lang, t, { total, missing, updated, phone, link, extra = '' }) {
  const T = words(lang), address = `/t/${t.id}`;
  const body = `<div class="card"><p class="good">${esc(updated ? T.updated : T.sent)}</p><p class="total">${money(lang, total)}</p>
${missing ? `<p>${esc(count(lang, missing, T.missing))}</p>` : ''}<p class="muted">${esc(fill(T.sees, phoneText(phone)))}</p></div>
<div class="card"><b>${esc(T.later)}</b><p class="muted">${esc(T.laterHint)}</p>
<input id="link" value="${esc(link)}" readonly aria-label="${esc(T.myLink)}" style="margin-bottom:10px"><button type="button" class="second" id="save">${esc(T.saveLink)}</button></div>
${extra}<a class="second button" href="${address}">${esc(T.open)}</a>`;
  const script = `try{localStorage.removeItem('offer:${t.id}')}catch{}
const i=document.getElementById('link'),b=document.getElementById('save');if(i.value.startsWith('/'))i.value=location.origin+i.value;i.onfocus=()=>i.select();
b.onclick=async()=>{try{if(navigator.share)await navigator.share({title:document.title,url:i.value});else{await navigator.clipboard.writeText(i.value);b.textContent=${js(T.copied)}}}catch(e){if(e.name!=='AbortError'){i.focus();b.textContent=${js(T.selected)}}}}`;
  return sheet(lang, { title: updated ? T.updated : T.sent, over: T.request, heading: t.title, body, script, address });
}

/** Заявка в каталог без кода из SMS: подтвердит менеджер. */
export const appliedCard = (lang, phone) => `<div class="card"><b>${esc(words(lang).applied)}</b><p class="muted">${esc(fill(words(lang).appliedHint, phoneText(phone)))}</p></div>`;
/** Запись в каталог не вышла, а предложение отправлено. */
export const catalogErrorCard = (lang, error) => `<div class="card"><b>${esc(words(lang).listing)}</b><p class="muted">${esc(errorText(lang, error))}</p></div>`;

/** Мастер убрал своё предложение. */
export function removedPage(lang, t) {
  const T = words(lang);
  return sheet(lang, { title: T.removed, over: T.request, heading: t.title, address: `/t/${t.id}`,
    body: `<div class="card"><p><b>${esc(T.removedText)}</b></p><p class="muted">${esc(T.removedHint)}</p></div><a class="second button" href="/t/${t.id}">${esc(T.openRequest)}</a>` });
}

/** «Подтвердить номер»: код на телефон из предложения. */
export const askCodeForm = (lang, t, key, phone) => `<form class="card" method="post" action="/t/${t.id}/code"><b>${esc(words(lang).confirm)}</b><p class="muted">${esc(fill(words(lang).confirmHint, phoneText(phone)))}</p><input type="hidden" name="key" value="${esc(key)}"><button class="second">${esc(words(lang).getCode)}</button></form>`;

/** Форма ввода кода из SMS; `what` — что подтверждаем (слово из tender-texts.js). */
export const codeForm = (lang, verify, what) => `<form class="card" method="post" action="/verify?lang=${lang}"><b>${esc(words(lang)[what])}</b><p class="muted">${esc(fill(words(lang).codeSent, phoneText(verify.phone)))}</p>
<input type="hidden" name="request" value="${esc(verify.id)}"><label>${esc(words(lang).code)}<input name="code" inputmode="numeric" autocomplete="one-time-code" maxlength="8" required></label><button style="margin-top:12px">${esc(words(lang).ok)}</button></form>`;

export const codePage = (lang, verify, what, back) => sheet(lang, { title: words(lang)[what], over: APP[lang], heading: words(lang)[what], address: esc(back), body: `${codeForm(lang, verify, 'enterCode')}<a class="quiet button" href="${esc(back)}">${esc(words(lang).back)}</a>` });

/** Готово: `what` и `phone` — что произошло, `link` — { href, title } куда дальше. */
export const donePage = (lang, what, { href, title, phone = '' }) => sheet(lang, { title: words(lang).done, over: APP[lang], heading: words(lang).done, address: esc(href), body: `<div class="card"><p class="good">${esc(fill(words(lang)[what], phoneText(phone)))}</p></div><a class="second button" href="${esc(href)}">${esc(words(lang)[title])}</a>` });

/** Запрос закрыт или его уже нет: мастер не виноват и сделать здесь ничего не может — только спросить заказчика. */
export const closedPage = (lang) => sheet(lang, { title: words(lang).closed, over: words(lang).request, heading: words(lang).closed, body: `<div class="card"><p>${esc(words(lang).stopped)}</p><p class="muted">${esc(words(lang).closedHint)}</p></div>` });

/** `form` — страница получена отправкой формы: по этому адресу её не открыть, языки внизу не нужны. */
export const errorPage = (lang, error, { form = false } = {}) => sheet(lang, { title: words(lang).failed, over: APP[lang], heading: words(lang).failed, langs: form ? false : undefined, body: `<div class="card"><p>${esc(errorText(lang, error))}</p></div>${form ? `<a class="second button" href="javascript:history.back()">${esc(words(lang).back)}</a>` : ''}` });

/** Рейтинг мастера по замерам приёмки: только приёмки, которые заказчик разрешил показать. */
export function ratingPage(lang, { cid, name, company, rating, listed, shown, byCall, works = [] }) {
  const T = words(lang), share = rating?.share == null ? '—' : `${Math.round(rating.share * 100)} %`;
  const catalog = listed ? `<div class="card muted">${esc(fill(T.inCatalog, day(lang, listed.at, true)))}${listed.city ? ` · ${esc(listed.city)}` : ''}.</div>` : '';
  const leave = listed ? `<form class="card" method="post" action="/c/${esc(cid)}/unlist?lang=${lang}"><b>${esc(T.you)}</b><p class="muted">${esc(byCall ? T.youCall : T.youCode)}</p><label>${esc(T.phone)}<input name="phone" type="tel" inputmode="tel" maxlength="24" required></label><button class="second" style="margin-top:12px">${esc(byCall ? T.ask : T.getCode)}</button></form>` : '';
  const list = shown.slice(-10).reverse().map((x) => `<div class="row"><div class="name">${esc(x.city || T.object)}<span>${esc(day(lang, x.at, true))}</span></div><div>${esc(fill(T.ofChecks, x.ok, x.checks))}</div></div>`).join('');
  // Только то, что показали заказчики после приёмки: сам мастер фото сюда не добавляет.
  const jobs = works.map((w) => `<div class="card"><b>${esc(w.title)}</b><p class="muted">${esc([w.city, w.days ? count(lang, w.days, T.worksDays) : '', w.price ? money(lang, w.price) : ''].filter(Boolean).join(' · '))}</p>${[w.before, w.after].filter(Boolean).map((src) => `<img src="${esc(src)}" alt="" loading="lazy" style="width:48%;margin:8px 1% 0;border-radius:10px">`).join('')}</div>`).join('');
  const about = rating ? `${count(lang, rating.checks, T.checks)} ${count(lang, rating.objects, T.objects)} · ${fill(T.defects, rating.defects)}.` : T.noneYet;
  return sheet(lang, { title: `${name} — ${T.rating}`, over: T.rating, heading: name, under: company || '',
    body: `<div class="card"><div class="total">${esc(fill(T.inNorm, share))}</div><p class="muted">${esc(`${about} ${T.measured}`)}</p></div>
${catalog}${jobs ? `<h2>${esc(T.worksTitle)}</h2>${jobs}` : ''}${list ? `<div class="card">${list}</div>` : ''}${leave}` });
}
