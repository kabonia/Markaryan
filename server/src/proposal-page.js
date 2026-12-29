// Страница предложения заказчику (/p/<id>): своя комната в 3D, цена с вариантами, сроки и платежи, подпись пальцем. Сцена и вид — те же,
// что у страницы 3D‑модели (model-page/), слова — на языке телефона заказчика. Ничего не грузит с других сайтов.
import { CSS, inRoom, viewer } from './model-page/page.js';
import { MODEL } from './model-page/texts.js';
import { inline } from './model-page/kit.js';
import { APP, LANGUAGES, day, esc, money } from './page-kit.js';

const WORDS = {
  ru: { over: 'Предложение', no: '№ %s', about: 'Комната в 3D, цена и сроки. Подписать можно здесь же.', from: 'Исполнитель', forWhom: 'Для: %s', city: 'г. %s', price: 'Цена', pick: 'Выберите вариант', total: 'Итого',
    term: 'Срок', start: 'Начало', until: 'Цена действует до', pays: 'Как платить', terms: 'Условия', notes: 'Что учли', sign: 'Согласен — подписать', own: 'Подпишет заказчик', signTitle: 'Подпись', name: 'Имя и фамилия', draw: 'Распишитесь пальцем', clear: 'Стереть',
    send: 'Подписать', sending: 'Отправляем…', call: 'Позвонить', signed: 'Подписано', signedBy: '%s, %s', chosen: 'Вариант: %s', copy: 'Скачать копию PDF', print: 'Сохранить копию', copySoon: 'Копию с двумя подписями исполнитель пришлёт на эту же страницу.',
    failed: 'Не отправилось. Проверьте интернет и нажмите ещё раз.', needName: 'Напишите имя и фамилию', needDraw: 'Распишитесь пальцем в рамке', agree: 'Подписывая, вы соглашаетесь с ценой, сроками и условиями на этой странице. Договор стороны подписывают отдельно.', old: 'Срок цены вышел. Попросите исполнителя обновить предложение.',
    link: 'Страница открывается до %s.', made: 'Сделано в приложении %s.' },
  en: { over: 'Proposal', no: 'No. %s', about: 'The room in 3D, the price and the dates. You can sign right here.', from: 'Contractor', forWhom: 'For: %s', city: '%s', price: 'Price', pick: 'Choose an option', total: 'Total',
    term: 'Duration', start: 'Start', until: 'Price valid until', pays: 'How to pay', terms: 'Terms', notes: 'What is included', sign: 'I agree — sign', own: 'The client signs here', signTitle: 'Signature', name: 'Full name', draw: 'Sign with your finger', clear: 'Clear',
    send: 'Sign', sending: 'Sending…', call: 'Call', signed: 'Signed', signedBy: '%s, %s', chosen: 'Option: %s', copy: 'Download the PDF copy', print: 'Save a copy', copySoon: 'The contractor will add a copy with both signatures to this page.',
    failed: 'It was not sent. Check the internet and try again.', needName: 'Enter your full name', needDraw: 'Sign inside the frame', agree: 'By signing you agree to the price, dates and terms on this page. A contract is signed separately.', old: 'The price has expired. Ask the contractor to update the proposal.',
    link: 'This page works until %s.', made: 'Made with %s.' },
  es: { over: 'Propuesta', no: 'N.º %s', about: 'La habitación en 3D, el precio y los plazos. Puede firmar aquí mismo.', from: 'Contratista', forWhom: 'Para: %s', city: '%s', price: 'Precio', pick: 'Elija una opción', total: 'Total',
    term: 'Plazo', start: 'Inicio', until: 'Precio válido hasta', pays: 'Cómo pagar', terms: 'Condiciones', notes: 'Qué incluye', sign: 'Acepto y firmo', own: 'Aquí firma el cliente', signTitle: 'Firma', name: 'Nombre y apellidos', draw: 'Firme con el dedo', clear: 'Borrar',
    send: 'Firmar', sending: 'Enviando…', call: 'Llamar', signed: 'Firmado', signedBy: '%s, %s', chosen: 'Opción: %s', copy: 'Descargar la copia en PDF', print: 'Guardar una copia', copySoon: 'El contratista añadirá a esta página la copia con las dos firmas.',
    failed: 'No se ha enviado. Revise internet e inténtelo de nuevo.', needName: 'Escriba su nombre y apellidos', needDraw: 'Firme dentro del marco', agree: 'Al firmar acepta el precio, los plazos y las condiciones de esta página. El contrato se firma aparte.', old: 'El precio ha caducado. Pida al contratista que actualice la propuesta.',
    link: 'La página funciona hasta el %s.', made: 'Hecho con %s.' },
  zh: { over: '报价方案', no: '编号 %s', about: '房间 3D 模型、价格和工期，可直接在此签名。', from: '施工方', forWhom: '客户：%s', city: '%s', price: '价格', pick: '请选择方案', total: '合计',
    term: '工期', start: '开工', until: '价格有效期至', pays: '付款方式', terms: '条款', notes: '包含内容', sign: '同意并签名', own: '由客户在此签名', signTitle: '签名', name: '姓名', draw: '请用手指签名', clear: '清除',
    send: '签名', sending: '正在发送…', call: '致电', signed: '已签名', signedBy: '%s，%s', chosen: '方案：%s', copy: '下载 PDF 副本', print: '保存副本', copySoon: '施工方会把双方签名的副本放到此页面。',
    failed: '发送失败，请检查网络后重试。', needName: '请填写姓名', needDraw: '请在框内签名', agree: '签名即表示您同意本页的价格、工期和条款。合同需另行签订。', old: '价格已过期，请联系施工方更新报价。',
    link: '页面有效期至 %s。', made: '由%s制作。' },
};
/** Срок цены вышел: такую уже не подписывают. */
export const expired = (offer) => Boolean(offer.until) && Date.parse(offer.until) + 86_400_000 < Date.now();
const fill = (text, ...values) => text.replace(/%s/g, () => String(values.shift() ?? ''));

const STYLE = `
.card{background:var(--card);border-radius:18px;padding:16px;min-width:0}.card h2{margin:0 0 10px;font-size:21px;line-height:1.2;font-weight:900;letter-spacing:-.02em}.info header p{margin:6px 0 0;color:#D0D2D5;font-size:15px}
.photo{border-radius:18px;overflow:hidden;background:var(--stage)}.photo img{display:block;width:100%;height:auto;max-height:64vh;object-fit:cover}
.line{display:flex;justify-content:space-between;gap:12px;padding:10px 0;border-top:1px solid var(--line);font-variant-numeric:tabular-nums}.line:first-of-type{border:0}.line b{white-space:nowrap}.line span small{display:block;color:var(--muted);font-size:15px}
.sum{display:flex;justify-content:space-between;align-items:baseline;gap:12px;border-top:2px solid var(--ink);padding-top:12px;margin-top:4px;font-weight:800}.sum b{font-size:30px;font-weight:900;letter-spacing:-.03em;font-variant-numeric:tabular-nums}
.pick{display:grid;gap:8px;margin:0 0 12px;padding:0;border:0}.pick label{display:flex;align-items:center;gap:12px;min-height:60px;padding:10px 14px;border-radius:14px;box-shadow:inset 0 0 0 1.5px var(--edge);cursor:pointer}.pick input{width:22px;height:22px;margin:0;flex:none;accent-color:#17181A}
.pick span{flex:1;min-width:0;font-weight:700}.pick small{display:block;color:var(--muted);font-size:15px;font-weight:400}.pick b{white-space:nowrap}.pick label:has(input:checked){background:rgba(255,196,0,.2);box-shadow:inset 0 0 0 2px #FFC400}
.gap,.card .button+.button,.done .button{margin-top:12px}.text p{margin:0 0 8px}.text p:last-child{margin:0}
button.button:disabled{opacity:.55;cursor:default}button.button,a.button{border:0;width:100%;font-family:inherit;cursor:pointer}.second{background:var(--card);color:var(--ink);box-shadow:inset 0 0 0 1.5px var(--edge);min-height:56px;font-size:18px}.word{background:none;border:0;color:var(--muted);font:600 16px/1.2 inherit;font-family:inherit;min-height:44px;text-decoration:underline;cursor:pointer}
.name{display:block;color:var(--muted);font-size:15px}.name input{display:block;width:100%;min-height:52px;margin-top:4px;padding:12px;border:1.5px solid var(--edge);border-radius:12px;background:var(--card);color:var(--ink);font:17px/1.3 inherit;font-family:inherit}
.pad{position:relative;margin:12px 0 0;border-radius:14px;background:#fff;box-shadow:inset 0 0 0 1.5px var(--edge);overflow:hidden}.pad canvas{display:block;width:100%;height:190px;touch-action:none;cursor:crosshair}.pad p{position:absolute;inset:0;margin:0;display:grid;place-items:center;color:#8A8C90;pointer-events:none}.pad i{position:absolute;left:16px;right:16px;bottom:44px;height:1px;background:#C9C9C4;pointer-events:none}
.bad{color:#C22F2F;font-weight:700}.done{box-shadow:inset 0 0 0 2px #1E7443}.done h2{color:#1E7443}.done img{display:block;height:88px;max-width:100%;object-fit:contain;object-position:left;background:#fff;border-radius:10px;padding:6px;margin:10px 0}
@media (prefers-color-scheme:dark){.bad{color:#FF7A6B}.done{box-shadow:inset 0 0 0 2px #4CC38A}.done h2{color:#4CC38A}}
.langs{display:flex;flex-wrap:wrap;gap:0 4px;margin-top:4px}.langs>*{padding:10px 8px 10px 0;color:inherit}.langs b{color:var(--ink)}form{margin:0}
@media print{.stage,.do,form,.langs,.word,.call{display:none!important}body,main,.info{display:block!important;height:auto!important;overflow:visible!important}.card{border:1px solid #ccc;margin:0 0 10px;break-inside:avoid}}`;

/** Что умеет страница: варианты цены, сколько смотрят каждую часть, подпись. Текст функции уходит в браузер как есть. */
function client() {
  const $ = (id) => document.getElementById(id), data = JSON.parse($('offer').textContent), W = data.words;
  // Страницу смотрит сам мастер из приложения: не «открыто», и за заказчика здесь не подписать.
  const own = location.hash === '#own';
  if (own) document.querySelectorAll('.langs a').forEach((a) => { a.hash = 'own'; });
  let choice = data.best;
  const show = () => { document.querySelectorAll('[data-option]').forEach((el) => { el.hidden = Number(el.dataset.option) !== choice; }); };
  document.querySelectorAll('input[name=option]').forEach((el) => el.addEventListener('change', () => { choice = Number(el.value); show(); }));
  show();
  // Сколько секунд какая часть на экране: мастер поймёт, о чём позвонить.
  const seen = {}, visible = new Map();
  if (!own) {
    const watch = new IntersectionObserver((list) => list.forEach((e) => visible.set(e.target.dataset.place, e.intersectionRatio)), { threshold: [0, 0.35, 0.7, 1] });
    document.querySelectorAll('[data-place]').forEach((el) => watch.observe(el));
    setInterval(() => {
      if (document.visibilityState !== 'visible') return;
      const best = [...visible].sort((a, b) => b[1] - a[1])[0];
      if (best && best[1] > 0) seen[best[0]] = (seen[best[0]] || 0) + 1;
    }, 1000);
    const tell = () => {
      if (!Object.keys(seen).length) return;
      try { navigator.sendBeacon(`${data.home}/look`, JSON.stringify({ seconds: seen, choice: data.many ? choice : undefined })); } catch { return; }
      for (const key of Object.keys(seen)) delete seen[key];
    };
    setInterval(tell, 15000);
    document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'hidden') tell(); });
  }
  $('print')?.addEventListener('click', () => window.print());
  const form = $('form');
  if (!form) return;
  const canvas = $('pad'), pen = canvas.getContext('2d'), hint = $('hint-pad'), wrong = $('wrong'), send = $('send');
  let drawn = 0, last = null;
  const size = () => {
    const box = canvas.getBoundingClientRect();
    if (!box.width || canvas.width === Math.round(box.width * 2)) return;
    canvas.width = Math.round(box.width * 2); canvas.height = Math.round(box.height * 2);
    pen.lineWidth = 5; pen.lineCap = pen.lineJoin = 'round'; pen.strokeStyle = '#1B2F6B'; drawn = 0; hint.hidden = false;
  };
  if (own) { $('open').disabled = true; $('open').textContent = W.own; }
  $('open').addEventListener('click', () => { $('open').hidden = true; form.hidden = false; size(); $('who').focus({ preventScroll: true }); form.scrollIntoView({ behavior: 'smooth', block: 'center' }); });
  addEventListener('resize', size);
  const point = (e) => { const box = canvas.getBoundingClientRect(); return [(e.clientX - box.left) * 2, (e.clientY - box.top) * 2]; };
  canvas.addEventListener('pointerdown', (e) => { size(); canvas.setPointerCapture(e.pointerId); last = point(e); hint.hidden = true; e.preventDefault(); });
  canvas.addEventListener('pointermove', (e) => {
    if (!last) return;
    const next = point(e);
    pen.beginPath(); pen.moveTo(...last); pen.lineTo(...next); pen.stroke();
    drawn += Math.hypot(next[0] - last[0], next[1] - last[1]); last = next;
  });
  for (const name of ['pointerup', 'pointercancel']) canvas.addEventListener(name, () => { last = null; });
  $('clear').addEventListener('click', () => { pen.clearRect(0, 0, canvas.width, canvas.height); drawn = 0; hint.hidden = false; });
  const fail = (words) => { wrong.textContent = words; wrong.hidden = false; send.disabled = false; send.textContent = W.send; };
  form.addEventListener('submit', async (e) => {
    e.preventDefault();
    const name = $('who').value.trim();
    if (name.length < 2) { $('who').focus(); return fail(W.needName); }
    if (drawn < 120) return fail(W.needDraw);
    wrong.hidden = true; send.disabled = true; send.textContent = W.sending;
    try {
      const answer = await fetch(`${data.home}/sign`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ name, option: choice, image: canvas.toDataURL('image/png') }) });
      if (answer.status === 404) { location.hash = ''; location.reload(); return; }
      if (answer.status === 409) return fail(W.old);
      if (!answer.ok) throw new Error(String(answer.status));
      location.hash = ''; location.reload();
    } catch { fail(W.failed); }
  });
}

const row = (title, value, note = '') => `<div class="line"><span>${esc(title)}${note ? `<small>${esc(note)}</small>` : ''}</span><b>${value}</b></div>`;

/** `offer` — запись предложения и `model` — что показать в 3D (modelShares.view) либо null. */
export function page(offer, { base = '', nonce = '', seen = '' } = {}) {
  const { id, model, options, best, signed } = offer, lang = Object.hasOwn(WORDS, offer.lang) ? offer.lang : 'ru', W = WORDS[lang];
  const home = `/p/${id}`, chosen = signed ? signed.option : best, many = options.length > 1 && !signed;
  const scene = model ? viewer({ ...model, lang }, offer.title, nonce) : null;
  const picture = offer.picture ? `${home}/room.jpg` : model?.poster ? `/m/${model.id}.jpg` : null;
  const number = offer.number ? fill(W.no, offer.number) : '';
  const price = (o, i) => `<div data-option="${i}"${i === chosen ? '' : ' hidden'}>${o.sections.map((s) => row(s.title, s.sum ? money(lang, s.sum) : '—')).join('')}
<div class="sum"><span>${esc(W.total)}</span><b>${money(lang, o.total)}</b></div></div>`;
  const pick = many ? `<fieldset class="pick" aria-label="${esc(W.pick)}">${options.map((o, i) => `<label><input type="radio" name="option" value="${i}"${i === chosen ? ' checked' : ''}><span>${esc(o.title)}${o.note ? `<small>${esc(o.note)}</small>` : ''}</span><b>${money(lang, o.total)}</b></label>`).join('')}</fieldset>` : '';
  const over = !signed && expired(offer);
  const facts = [offer.term && row(W.term, esc(offer.term)), offer.start && row(W.start, esc(offer.start)), offer.until && !signed && row(W.until, esc(day(lang, offer.until, true)))].filter(Boolean).join('');
  const payList = options.map((o, i) => (o.pays.length ? `<div data-option="${i}"${i === chosen ? '' : ' hidden'}>${o.pays.map((p) => row(p.title, p.sum ? money(lang, p.sum) : '', p.note)).join('')}</div>` : '')).join('');
  const texts = (title, all) => (all.length ? `<section class="card text"><h2>${esc(title)}</h2>${all.map((t) => `<p>${esc(t)}</p>`).join('')}</section>` : '');
  const phone = String(offer.maker?.phone || '').replace(/[^\d+]/g, '');
  const call = phone.length >= 10 ? `<a class="button second call" href="tel:${esc(phone)}">${esc(W.call)}</a>` : '';
  const date = signed ? new Date(signed.at).toLocaleString({ ru: 'ru-RU', en: 'en-GB', es: 'es-ES', zh: 'zh-CN' }[lang], { day: 'numeric', month: 'long', year: 'numeric', hour: '2-digit', minute: '2-digit', timeZone: 'Europe/Moscow', timeZoneName: 'short' }).replace('GMT+3', lang === 'ru' ? 'МСК' : 'GMT+3') : '';
  const signature = signed
    ? `<section class="card done" data-place="sign"><h2>${esc(W.signed)}</h2><div>${esc(fill(W.signedBy, signed.name, date))}</div>${options.length > 1 ? `<div>${esc(fill(W.chosen, options[signed.option].title))}</div>` : ''}<img src="${home}/sign.png" alt="${esc(W.signTitle)}">
${offer.copy ? `<a class="button" href="${home}/copy.pdf" download="${esc(offer.number || 'offer')}.pdf">${esc(W.copy)}</a>` : `<p class="muted">${esc(W.copySoon)}</p><button class="button second" id="print" type="button">${esc(W.print)}</button>`}</section>`
    : over ? '' : `<section class="card" data-place="sign"><button class="button" id="open" type="button">${esc(W.sign)}</button><form id="form" hidden novalidate><h2>${esc(W.signTitle)}</h2><label class="name">${esc(W.name)}<input id="who" autocomplete="name" maxlength="80" value="${esc(offer.client)}"></label>
<div class="pad"><canvas id="pad" aria-label="${esc(W.draw)}"></canvas><i></i><p id="hint-pad">${esc(W.draw)}</p></div><button class="word" id="clear" type="button">${esc(W.clear)}</button>
<p class="bad" id="wrong" role="alert" hidden></p><button class="button" id="send">${esc(W.send)}</button></form><p class="muted gap">${esc(W.agree)}</p></section>`;
  const langs = Object.keys(LANGUAGES).map((code) => (code === lang ? `<b lang="${code}">${LANGUAGES[code]}</b>` : `<a lang="${code}" href="${home}?lang=${code}" rel="nofollow">${LANGUAGES[code]}</a>`)).join('');
  const data = { home, best: chosen, many, words: Object.fromEntries(['send', 'sending', 'failed', 'needName', 'needDraw', 'old', 'own'].map((key) => [key, W[key]])) };
  const title = [offer.title, number].filter(Boolean).join(' — ');
  const maker = offer.maker?.name ? `<section class="card"><small class="muted">${esc(W.from)}</small><div><b>${esc(offer.maker.name)}</b></div>${offer.maker.about ? `<p class="muted">${esc(offer.maker.about)}</p>` : ''}${call ? `<div class="gap">${call}</div>` : ''}</section>` : call;
  return `<!doctype html><html lang="${lang === 'zh' ? 'zh-Hans' : lang}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="robots" content="noindex"><meta name="format-detection" content="telephone=no"><meta name="color-scheme" content="light dark"><link rel="icon" href="data:,"><title>${esc(title)}</title>
<meta name="description" content="${esc(W.about)}"><meta property="og:type" content="website"><meta property="og:title" content="${esc(title)}"><meta property="og:description" content="${esc(W.about)}">${picture ? `<meta property="og:image" content="${esc(base + picture)}"><meta name="twitter:card" content="summary_large_image">` : ''}
<style nonce="${nonce}">${CSS}${STYLE}</style></head><body><main>
${scene ? scene.stage.replace('<section class="stage"', '<section class="stage" data-place="model"') : picture ? `<section class="photo" data-place="model"><img src="${picture}" alt="${esc(offer.title)}"></section>` : ''}
<section class="info">
<header><small>${esc([W.over, number].filter(Boolean).join(' · '))}</small><h1>${esc(offer.title)}</h1><p>${esc([offer.client && fill(W.forWhom, offer.client), offer.city && fill(W.city, offer.city)].filter(Boolean).join(' · '))}</p></header>
${scene ? `<div class="do">${inRoom({ ...model, lang })}</div><p class="muted" id="no-ar" hidden>${esc(MODEL[lang].noAR)}</p>` : ''}
${signed ? signature : ''}
<section class="card" data-place="price"><h2>${esc(many ? W.pick : W.price)}</h2>${pick}${options.map(price).join('')}</section>
${facts ? `<section class="card" data-place="terms">${facts}</section>` : ''}${over ? `<p class="bad">${esc(W.old)}</p>` : ''}
${payList ? `<section class="card" data-place="terms"><h2>${esc(W.pays)}</h2>${payList}</section>` : ''}${texts(W.terms, offer.terms)}${texts(W.notes, offer.notes)}
${maker}${signed ? '' : signature}
<footer>${esc(fill(W.link, day(lang, offer.expires, true)))} ${esc(fill(W.made, APP[lang]))}<nav class="langs">${langs}</nav></footer>
</section></main>
<script type="application/json" id="offer" nonce="${nonce}">${inline(data)}</script><script nonce="${nonce}">(${client})()</script>${scene?.code ?? ''}${seen}</body></html>`;
}
