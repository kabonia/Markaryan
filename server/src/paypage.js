// Оплата на сайте (Россия, ЮKassa): номер аккаунта из приложения, почта для чека, что покупают, СБП или карта. После банка —
// страница с итогом именно этого платежа (payments.js, stateOf).
import { PRODUCTS, HIDDEN_PRODUCTS, product } from './billing.js';
import { count, esc, field, money, shell } from './page-kit.js';
import { yookassaReady } from './payments.js';

const page = (options) => shell({ lang: 'ru', langs: false, foot: '<a href="/support?lang=ru">Написать нам</a> · <a href="/privacy?lang=ru">Политика конфиденциальности</a>', ...options });
/** Где это в приложении: сайт не знает, какая у человека версия. */
const CREDITS = 'Профиль → «Кредиты» (в прежней версии — «Тарифы и баланс»)';
const credits = (n) => count('ru', n, { one: '%s кредит', few: '%s кредита', many: '%s кредитов' });

export function payPage(chosen = '') {
  // Скрытое (BILLING_HIDDEN) — как в приложении: не показываем.
  const list = PRODUCTS.filter((p) => p.rub && !HIDDEN_PRODUCTS.has(p.id));
  if (!yookassaReady() || !list.length) {
    return page({ title: 'Оплата на сайте', heading: 'Оплата на сайте пока не работает', body: `<div class="card"><p>Кредиты можно купить в приложении: ${CREDITS}.</p></div>` });
  }
  const first = list.some((p) => p.id === chosen) ? chosen : list[0].id;
  const about = (p) => (p.includes ? `${p.includes} · не сгорает` : p.plan ? `${credits(p.credits)}${p.monthly ? ' каждый месяц' : ''} · все функции` : 'не сгорают');
  const rows = list.map((p) => `<label class="pick"><input type="radio" name="product" value="${p.id}"${p.id === first ? ' checked' : ''}><span class="name">${esc(p.title)}<span>${esc(about(p))}</span></span><b>${money('ru', p.rub)}</b></label>`).join('');
  const way = (value, title, checked) => `<label class="chip"><input type="radio" name="method" value="${value}"${checked ? ' checked' : ''}><span>${title}</span></label>`;
  const body = `<form id="f" style="display:grid;gap:14px">
<div class="card" style="display:grid;gap:16px">${field('code', 'Номер аккаунта', 'required maxlength="60" placeholder="SP-XXXX-XXXX" autocomplete="off" autocapitalize="characters" autocorrect="off" spellcheck="false"', { hint: 'В приложении: Профиль → «Написать нам», внизу. В прежней версии — «Тарифы и баланс».' })}
${field('email', 'Почта для чека', 'required type="email" maxlength="120" autocomplete="email" placeholder="you@mail.ru"')}</div>
<h2>Что покупаете</h2><div class="card" style="display:grid;gap:10px">${rows}</div>
<h2>Как платите</h2><div class="card"><div class="chips">${way('sbp', 'СБП', true)}${way('card', 'Банковская карта')}</div></div>
<div class="card bad" role="alert" id="err" hidden></div>
<button>Перейти к оплате</button>
<p class="muted" style="margin:0 2px">Оплата через ЮKassa, чек придёт на почту. Кредиты появятся в приложении сразу.${list.some((p) => p.plan) && process.env.YOOKASSA_RECURRING === '1' ? ' Подписка продлевается сама, отключить её можно в приложении.' : ''}</p></form>`;
  const script = `const f=document.getElementById('f'),err=document.getElementById('err'),b=f.querySelector('button'),code=new URLSearchParams(location.search).get('code');if(code)f.elements.code.value=code;
f.addEventListener('submit',async e=>{e.preventDefault();err.hidden=true;b.disabled=true;b.textContent='Открываем оплату…';
try{const r=await fetch('/v1/pay/yookassa/create',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({...Object.fromEntries(new FormData(f)),origin:location.origin})});const j=await r.json().catch(()=>({}));if(!r.ok||!j.url)throw new Error(j.error||'Не удалось начать оплату. Попробуйте ещё раз.');location.href=j.url}
catch(x){err.innerHTML='<b></b>';err.firstChild.textContent=x instanceof TypeError?'Нет связи. Проверьте интернет и попробуйте ещё раз.':x.message;err.hidden=false;err.scrollIntoView({block:'center'});b.disabled=false;b.textContent='Перейти к оплате'}});
addEventListener('pageshow',e=>{if(e.persisted){b.disabled=false;b.textContent='Перейти к оплате'}})`;
  return page({ title: 'Кредиты СтройПлан 3D', heading: 'Кредиты и пакеты', under: 'Для функций с ИИ: дизайн, рендер, сметы по документам.', body, script });
}

/** Почему банк отказал — то, с чем человек может что‑то сделать; остальное просто «не прошла». */
const REASONS = {
  insufficient_funds: 'На счёте не хватило денег.', expired_on_confirmation: 'Время на оплату вышло.', card_expired: 'У карты закончился срок.',
  invalid_card_number: 'Номер карты введён с ошибкой.', invalid_csc: 'Код с обратной стороны карты введён с ошибкой.', '3d_secure_failed': 'Банк не получил код подтверждения.',
  payment_method_restricted: 'Банк ограничил эту карту.', payment_method_limit_exceeded: 'Превышен лимит банка на оплату.',
};

/** Человек вернулся из банка. `result` — payments.stateOf: оплачено, не прошло, ещё ждём или платёж не узнать. */
export function donePage({ state, product: id, code, reason } = {}) {
  const what = product(id), again = `/pay${code ? `?${new URLSearchParams({ code, ...(what ? { product: what.id } : {}) })}` : ''}`;
  const retry = (kind) => `<a class="${kind} button" href="${esc(again)}">Попробовать ещё раз</a>`;
  if (state === 'paid') {
    return page({ title: 'Оплачено', heading: 'Оплачено', body: `<div class="card"><p class="good">${esc(what?.title ?? 'Покупка')} — уже в приложении</p><p>Откройте его: ${CREDITS}.</p><p class="muted">Чек придёт на почту.</p></div>` });
  }
  if (state === 'canceled') {
    return page({ title: 'Оплата не прошла', heading: 'Оплата не прошла', body: `<div class="card"><p>${REASONS[reason] ?? 'Банк отменил оплату.'} Деньги не списаны.</p></div>${retry('')}` });
  }
  if (state === 'pending') {
    // Как только банк ответит, страница перезагрузится сама; две минуты тишины — подсказать, что делать.
    const script = `const started=Date.now(),wait=document.getElementById('wait'),late=document.getElementById('late');async function ask(){try{const r=await fetch('/v1/pay/state'+location.search);if(r.ok&&(await r.json()).state!=='pending')return location.reload()}catch{}
if(Date.now()-started>120000){wait.hidden=true;late.hidden=false}setTimeout(ask,Date.now()-started>120000?15000:3500)}setTimeout(ask,3500)`;
    return page({ title: 'Проверяем оплату', heading: 'Проверяем оплату', script, body: `<div class="card" id="wait"><p><b>Обычно до минуты.</b></p><p class="muted">Страница обновится сама. Её можно закрыть: кредиты придут в приложение и так.</p></div>
<div id="late" hidden><div class="card" style="margin-bottom:14px"><p><b>Банк ещё не ответил.</b></p><p class="muted">Оплатили — кредиты появятся в приложении сами. Передумали или отменили — деньги не спишутся.</p></div>${retry('second')}</div>` });
  }
  return page({ title: 'Оплата', heading: 'Проверьте кредиты в приложении', body: `<div class="card"><p>Если банк подтвердил оплату, они уже там: ${CREDITS}.</p><p class="muted">Не пришли за час — напишите нам, разберёмся.</p></div>${retry('second')}` });
}
