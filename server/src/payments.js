// Payments: ЮKassa (Russia — СБП and cards, autopay for plans, 54‑ФЗ receipts) and the App Store (USA and the rest —
// in‑app purchases paid with Apple Pay / the Apple ID card). Both only add credits through billing.grant (idempotent).
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { ApiError, request, readJSON } from './util.js';
import { writeWhole } from './files.js';
import { limiter } from './guard.js';
import * as billing from './billing.js';
import * as people from './people.js';

// ---------- ЮKassa ----------

const yk = () => ({
  shopId: process.env.YOOKASSA_SHOP_ID || '', secret: process.env.YOOKASSA_SECRET_KEY || '',
  vat: Number(process.env.YOOKASSA_VAT_CODE || 1), // 1 — без НДС (УСН); for ОСН set the code of your VAT rate
  recurring: process.env.YOOKASSA_RECURRING === '1', returnUrl: process.env.PAY_RETURN_URL || '',
});
export const yookassaReady = () => Boolean(yk().shopId && yk().secret);

let fetchImpl = (url, options) => request(url, options, 30_000);
export function setFetch(fn) { fetchImpl = fn || ((url, options) => request(url, options, 30_000)); }

async function ykApi(method, pathName, body, idempotenceKey = crypto.randomUUID()) {
  const { shopId, secret } = yk();
  if (!shopId || !secret) throw new ApiError(503, 'Оплата ещё не подключена.');
  const response = await fetchImpl(`https://api.yookassa.ru/v3/${pathName}`, {
    method,
    headers: { Authorization: `Basic ${Buffer.from(`${shopId}:${secret}`).toString('base64')}`, 'Content-Type': 'application/json', 'Idempotence-Key': idempotenceKey },
    body: body ? JSON.stringify(body) : undefined,
  });
  const result = await readJSON(response);
  if (!response.ok) throw new ApiError(502, `ЮKassa: ${result?.description || `ошибка ${response.status}`}`);
  return result;
}

const receipt = (p, email) => ({
  customer: { email },
  items: [{ description: p.title.slice(0, 128), quantity: '1.00', amount: { value: p.rub.toFixed(2), currency: 'RUB' }, vat_code: yk().vat, payment_subject: 'service', payment_mode: 'full_payment' }],
});

/**
 * Куда ЮKassa вернёт человека после оплаты: PAY_RETURN_URL; иначе страница оплаты (PAY_PAGE_URL); адрес из запроса —
 * только как запасной и только https без пути (иначе — открытый редирект на чужой сайт после оплаты).
 */
function returnUrl(origin) {
  if (yk().returnUrl) return yk().returnUrl;
  try {
    if (process.env.PAY_PAGE_URL) return `${new URL(process.env.PAY_PAGE_URL).origin}/pay/done`;
  } catch { /* неверный PAY_PAGE_URL — ниже */ }
  const clean = String(origin || '').replace(/\/$/, '');
  if (!/^https:\/\/[a-z0-9.-]+(:\d+)?$/i.test(clean)) throw new ApiError(400, 'Откройте страницу оплаты заново.');
  return `${clean}/pay/done`;
}

// Метка в адресе возврата → платёж: человек вернулся из банка, и страница узнаёт, чем кончилась именно его оплата.
const marksFile = () => path.join(config.dataDir, 'pay-marks.json');
const MARK_DAYS = 7;
function marks() {
  try { return JSON.parse(fs.readFileSync(marksFile(), 'utf8')); } catch { return {}; }
}
function remember(mark, id) {
  const now = Date.now(), fresh = Object.entries(marks()).filter(([, m]) => now - m.at < MARK_DAYS * 86_400_000).slice(-5_000);
  writeWhole(marksFile(), JSON.stringify({ ...Object.fromEntries(fresh), [mark]: { id, at: now } }));
}
const answers = new Map(); // метка → { at, promise }: ЮKassa спрашиваем не чаще раза в 3 секунды на платёж
/**
 * Чем кончилась оплата: { state: 'paid' | 'pending' | 'canceled' | 'unknown', product, code, reason }. Оплаченная сразу
 * засчитывается — не дожидаясь уведомления от ЮKassa.
 */
export async function stateOf(mark) {
  const known = answers.get(mark);
  if (known && (known.final || Date.now() - known.at < 3_000)) return known.promise;
  const payment = /^[\w-]{12}$/.test(String(mark ?? '')) ? marks()[mark] : null;
  if (!payment) return { state: 'unknown' };
  const entry = { at: Date.now(), final: false, promise: null };
  entry.promise = applyYookassa(payment.id).then(({ status, installId, product, reason }) => {
    const state = status === 'succeeded' ? 'paid' : status === 'canceled' ? 'canceled' : 'pending';
    entry.final = state !== 'pending';
    return { state, product, reason, code: installId ? billing.codeFor(installId) : undefined };
  }).catch((error) => { console.warn('[pay] состояние платежа:', error.message); return { state: 'pending' }; });
  answers.set(mark, entry);
  if (answers.size > 1_000) answers.delete(answers.keys().next().value);
  return entry.promise;
}

/** Оплат с одного адреса в час — чтобы номера аккаунтов не подбирали формой. */
const orders = limiter({ max: 20, ms: 3_600_000 });

/** The payment page sends the account number, e‑mail (for the receipt), product and method; answer — where to pay. */
export async function createYookassa(body, ip = '') {
  if (ip && !orders.take(ip)) throw new ApiError(429, 'Слишком много попыток подряд. Попробуйте через час.');
  const found = billing.findByCode(body?.code);
  if (!found) throw new ApiError(404, 'Такого номера аккаунта нет. Он в приложении: Профиль → «Написать нам», внизу. В прежней версии — «Тарифы и баланс».');
  const p = billing.product(String(body?.product || ''));
  if (!p?.rub) throw new ApiError(400, 'Выберите тариф.');
  // Скрытое (BILLING_HIDDEN) не продаём и на сайте: страница его не показывает, прямой запрос — тоже нет.
  if (!billing.PRODUCTS.some((x) => x.id === p.id) || billing.HIDDEN_PRODUCTS.has(p.id)) throw new ApiError(400, 'Этот тариф сейчас недоступен — выберите другой.');
  const email = String(body?.email || '').trim().slice(0, 120);
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) throw new ApiError(400, 'Укажите почту — на неё придёт чек.');
  const method = body?.method === 'card' ? 'bank_card' : 'sbp', mark = crypto.randomBytes(9).toString('base64url');
  const payment = await ykApi('POST', 'payments', {
    amount: { value: p.rub.toFixed(2), currency: 'RUB' },
    capture: true,
    payment_method_data: { type: method },
    confirmation: { type: 'redirect', return_url: withMark(returnUrl(body?.origin), mark) },
    description: `${p.title}, аккаунт ${found.account.code}`.slice(0, 128),
    save_payment_method: Boolean(p.plan && yk().recurring),
    receipt: receipt(p, email),
    metadata: { installId: found.installId, product: p.id, email },
  });
  remember(mark, payment.id);
  return { id: payment.id, url: payment.confirmation?.confirmation_url };
}
function withMark(address, mark) {
  const url = new URL(address);
  url.searchParams.set('p', mark);
  return url.href;
}

/** Applies a payment after checking it with ЮKassa itself (the webhook body is never trusted on its own). */
export async function applyYookassa(paymentId) {
  const payment = await ykApi('GET', `payments/${encodeURIComponent(paymentId)}`);
  const { installId, product, email } = payment.metadata || {};
  if (payment.status !== 'succeeded' || !payment.paid) return { status: payment.status, installId, product, reason: payment.cancellation_details?.reason };
  if (!installId || !product) return { status: 'ignored' };
  const result = billing.grant(installId, product, 'yookassa', `yk:${payment.id}`);
  // Способ оплаты запоминается с первой отметкой об оплате. Повторное уведомление и открытая ещё раз страница «Оплачено» не
  // включают автоплатёж, который человек с тех пор выключил.
  if (!result.duplicate && payment.payment_method?.saved && billing.product(product)?.plan) {
    const card = payment.payment_method.card;
    billing.setPaymentMethod(installId, { id: payment.payment_method.id, product, email, title: card ? `${card.card_type || 'Карта'} •${card.last4}` : 'СБП' });
  }
  return { status: 'succeeded', duplicate: result.duplicate, installId, product };
}

/** Уведомления ЮKassa: каждое — запрос к ней же, поэтому с одного адреса — не чаще (на 429 она пришлёт ещё раз). */
const notices = limiter({ max: 300, ms: 60_000 });
export async function yookassaWebhook(body, ip = '') {
  if (ip && !notices.take(ip)) throw new ApiError(429, 'Слишком много уведомлений подряд.', { retryable: true });
  // A refund: the credits of that payment are taken back (checked with ЮKassa).
  if (String(body?.event || '').startsWith('refund.')) {
    const refund = await ykApi('GET', `refunds/${encodeURIComponent(String(body?.object?.id || ''))}`);
    if (refund.status !== 'succeeded') return { status: refund.status };
    // Частичный возврат — забираем ту же долю покупки (возврат 100 ₽ из 5 490 ₽ не должен снимать все кредиты).
    // Несколько частичных возвратов одной оплаты: каждый — своей долей, по своему номеру.
    const payment = await ykApi('GET', `payments/${encodeURIComponent(refund.payment_id)}`);
    const paid = Number(payment?.amount?.value) || 0;
    const back = Number(refund?.amount?.value) || 0;
    const fraction = paid > 0 && back > 0 ? Math.min(1, back / paid) : 1;
    return billing.revoke(`yk:${refund.payment_id}`, 'yookassa', { fraction, refundId: refund.id });
  }
  const id = body?.object?.id;
  if (typeof id !== 'string' || !/^[0-9a-f-]{20,50}$/i.test(id)) throw new ApiError(400, 'Неверное уведомление.');
  const { status, duplicate } = await applyYookassa(id);
  return { status, ...(duplicate === undefined ? {} : { duplicate }) };
}

/** Autopay: a day before a plan ends, its saved card / СБП account is charged again (only when autopay is on). */
export async function renewPlans(now = Date.now()) {
  if (!yookassaReady()) return 0;
  let started = 0;
  for (const [installId, acc] of billing.allAccounts()) {
    const plan = acc.plan, pay = acc.autopay;
    if (!plan || !pay?.on || plan.source !== 'yookassa') continue;
    const until = Date.parse(plan.until);
    if (until - now > 86_400_000 || now - until > 3 * 86_400_000) continue;
    if (pay.lastTry && now - Date.parse(pay.lastTry) < 12 * 3_600_000) continue;
    const p = billing.product(pay.product);
    if (!p) continue;
    pay.lastTry = new Date(now).toISOString();
    billing.persist();
    try {
      // Один ключ на одно продление (установка, товар, до какого числа план): повтор после сбоя или перезапуска
      // сервера ЮKassa не проведёт второй раз — вернёт тот же платёж.
      const key = crypto.createHash('sha256').update(`renew:${installId}:${p.id}:${plan.until}`).digest('hex').slice(0, 64);
      const payment = await ykApi('POST', 'payments', {
        amount: { value: p.rub.toFixed(2), currency: 'RUB' }, capture: true, payment_method_id: pay.id,
        description: `${p.title}, продление, аккаунт ${acc.code}`.slice(0, 128), receipt: receipt(p, pay.email),
        metadata: { installId, product: p.id, email: pay.email },
      }, key);
      if (payment.status === 'succeeded') billing.grant(installId, p.id, 'yookassa', `yk:${payment.id}`);
      started += 1;
    } catch (error) { console.warn('[pay] renew', acc.code, error.message); }
  }
  return started;
}

// ---------- App Store (StoreKit 2 signed transactions) ----------

const APPLE_ROOT_G3_SHA256 = '63:34:3A:BF:B8:9A:6A:03:EB:B5:7E:9B:3F:5F:A7:BE:7C:4F:5C:75:6F:30:17:B3:A8:C4:88:C3:65:3E:91:79';
// Через запятую — несколько (переезд на другой аккаунт разработчика: покупки старых и новых сборок).
export const bundleIds = () => String(process.env.APPLE_BUNDLE_ID || 'com.sochiart.markaryan').split(',').map((s) => s.trim()).filter(Boolean);
const ourBundle = (id) => bundleIds().includes(String(id || ''));

// Назначение сертификатов App Store (расширения Apple): лист подписывает покупки, промежуточный — Apple WWDR.
const APPLE_LEAF_OID = Buffer.from('060a2a864886f7636406' + '0b01', 'hex');        // 1.2.840.113635.100.6.11.1
const APPLE_INTERMEDIATE_OID = Buffer.from('060a2a864886f7636406' + '0201', 'hex'); // 1.2.840.113635.100.6.2.1
/** Есть ли у сертификата расширение с этим OID: за OID сразу идёт значение (0x04) или признак critical (0x01 0x01 0xff). */
function hasExtension(cert, oid) {
  for (let at = cert.raw.indexOf(oid); at >= 0; at = cert.raw.indexOf(oid, at + 1)) {
    const next = at + oid.length;
    if (cert.raw[next] === 0x04 || (cert.raw[next] === 0x01 && cert.raw[next + 1] === 0x01 && cert.raw[next + 3] === 0x04)) return true;
  }
  return false;
}

/** Verifies a JWS signed by the App Store: the chain up to Apple Root CA G3, the certificate purposes and the ES256 signature. Returns the payload. */
export function verifyAppleJWS(jws, { rootFingerprint = APPLE_ROOT_G3_SHA256 } = {}) {
  const parts = String(jws || '').split('.');
  if (parts.length !== 3) throw new ApiError(400, 'Неверная покупка.');
  const header = JSON.parse(Buffer.from(parts[0], 'base64url').toString('utf8'));
  const chain = (header.x5c || []).map((der) => new crypto.X509Certificate(Buffer.from(der, 'base64')));
  if (header.alg !== 'ES256' || chain.length < 3) throw new ApiError(400, 'Неверная подпись покупки.');
  const [leaf, intermediate, root] = chain;
  const now = Date.now();
  const valid = (c) => Date.parse(c.validFrom) <= now && now <= Date.parse(c.validTo);
  if (root.fingerprint256 !== rootFingerprint || !chain.every(valid)
    || !leaf.verify(intermediate.publicKey) || !intermediate.verify(root.publicKey)
    || !intermediate.ca || leaf.ca || !hasExtension(leaf, APPLE_LEAF_OID) || !hasExtension(intermediate, APPLE_INTERMEDIATE_OID)) throw new ApiError(400, 'Подпись покупки не от Apple.');
  const ok = crypto.verify('sha256', Buffer.from(`${parts[0]}.${parts[1]}`), { key: leaf.publicKey, dsaEncoding: 'ieee-p1363' }, Buffer.from(parts[2], 'base64url'));
  if (!ok) throw new ApiError(400, 'Подпись покупки не сходится.');
  return JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'));
}

/**
 * Доказательство сборки TestFlight для подарка разработчикам: AppTransaction из StoreKit 2 (заголовок X-App-Transaction),
 * подписанная Apple (цепочка до Apple Root CA G3), нашего приложения, среда Sandbox (TestFlight). Сборки App Store
 * получают среду Production, Xcode — подпись не от Apple. Возвращает {channel, id} — id одной покупки приложения на
 * Apple ID тестировщика, чтобы одна AppTransaction не дала подарок многим установкам; иначе null.
 */
export function testflightProof(jws, options) {
  try {
    if (!jws || String(jws).length > 16_384) return null;
    const tx = verifyAppleJWS(jws, options);
    if (!ourBundle(tx.bundleId) || (tx.receiptType ?? tx.environment) !== 'Sandbox') return null;
    const id = tx.appTransactionId || tx.originalPurchaseDate;
    return id ? { channel: 'testflight', id: `at:${id}` } : null;
  } catch { return null; }
}

/**
 * Номер приложения на Apple ID человека (AppTransaction из StoreKit 2, подписана Apple; App Store и TestFlight): один и тот
 * же после переустановки и на новом iPhone, у каждого в семье свой. Имени и почты в нём нет. Нет или чужое — null.
 */
export function appPerson(jws, options) {
  try {
    if (!jws || String(jws).length > 16_384) return null;
    const tx = verifyAppleJWS(jws, options);
    return ourBundle(tx.bundleId) ? personOf(tx) : null;
  } catch { return null; }
}
/** appTransactionId из подписанных данных; у сборок Xcode — «0», у старых систем его нет. */
const personOf = (tx) => (/^[1-9]\d{3,}$/.test(String(tx.appTransactionId ?? '')) ? String(tx.appTransactionId) : null);

/** Бесплатный пробный период подписки (вводное предложение FREE_TRIAL): денег нет — кредиты только на пробу. */
export const isFreeTrial = (tx) => tx?.offerDiscountType === 'FREE_TRIAL' || (Number(tx?.offerType) === 1 && Number(tx?.price) === 0);

/**
 * One App Store transaction → credits (and the plan until its expiry). Each renewal is a new transaction id.
 * Отозванная (возврат денег) — забрать всё, что она дала; переход на подписку выше — забрать неиспользованную часть
 * старой (Apple вернул за неё деньги).
 */
/**
 * Тестовые покупки (среда Sandbox: проверка Apple, TestFlight, Xcode) денег не приносят. Проверяющий Apple покупает
 * именно в Sandbox против боевого сервера, поэтому они засчитываются — с пометкой sandbox и с потолками
 * (billing.grantSandbox). Засчитываются только привязанные к номеру установки (appAccountToken — приложение ставит его
 * всегда): потолки считаются по этому номеру. APPLE_ALLOW_SANDBOX=1 — как настоящие (только тестовый сервер!).
 */
export const sandboxAllowed = () => process.env.APPLE_ALLOW_SANDBOX === '1';
const isSandbox = (tx) => String(tx?.environment || '').toLowerCase() === 'sandbox';

/** Цепочка подписки: один номер на все её продления. */
const chainOf = (tx) => (tx.originalTransactionId ? `as:${tx.originalTransactionId}` : undefined);
/**
 * Покупка с номером другой установки. App Store отдаёт её приложению только с тем же Apple ID, поэтому:
 * — та установка удалена или серверу не известна — покупка этой;
 * — подписка — и при живой прежней установке (новый iPhone, второе устройство), но только подлинному приложению.
 * Разовая покупка живой установки остаётся за ней. `person` — Apple ID этого приложения (appPerson), если он известен.
 */
function mayTake(owner, tx, p, { attested, person }) {
  if (person && tx.appTransactionId && person !== String(tx.appTransactionId)) return false;
  return !billing.isKnown(owner) || (Boolean(p?.plan) && attested);
}

/** Чья покупка: приложение ставит в неё номер своей установки, а человек с тех пор мог войти в аккаунт (people.js). */
const ownerOf = (tx) => (tx.appAccountToken ? people.idFor(String(tx.appAccountToken).toUpperCase()) : null);
/**
 * `notified` — покупку прислал сам App Store (уведомление), а не приложение; `here` — человек нажал «Восстановить покупки»:
 * подписка дальше — этой установке.
 */
export function applyAppleTransaction(installId, tx, { attested = false, person = null, notified = false, here = false } = {}) {
  if (!ourBundle(tx.bundleId)) throw new ApiError(400, 'Покупка из другого приложения.');
  const sandbox = isSandbox(tx) && !sandboxAllowed();
  const owner = ownerOf(tx);
  const foreign = Boolean(owner) && owner !== String(installId).toUpperCase();
  const p = billing.product(tx.productId);
  if (!notified && foreign && !mayTake(owner, tx, p, { attested, person })) throw new ApiError(403, 'Покупка другого аккаунта.');
  if (tx.revocationDate) {
    if (tx.isUpgraded && tx.expiresDate && tx.purchaseDate) {
      const unused = (tx.expiresDate - tx.revocationDate) / Math.max(1, tx.expiresDate - tx.purchaseDate);
      return billing.revoke(`as:${tx.transactionId}`, 'appstore', { fraction: unused });
    }
    return billing.revoke(`as:${tx.transactionId}`, 'appstore');
  }
  if (tx.expiresDate && tx.expiresDate < Date.now()) return { status: 'expired' };
  if (!p) return { status: 'unknown-product' };
  if (sandbox && !tx.appAccountToken) return { status: 'sandbox' };
  const ref = `as:${tx.transactionId}`, chain = p.plan ? chainOf(tx) : undefined;
  const until = tx.expiresDate ? new Date(tx.expiresDate).toISOString() : undefined, trial = Boolean(p.plan) && isFreeTrial(tx);
  // Продление или новая покупка — по признаку Apple.
  const reason = typeof tx.transactionReason === 'string' ? tx.transactionReason.toUpperCase() : undefined;
  if (notified && billing.isErased(installId)) {
    // Данные установки удалены, а подписка продлевается: период дождётся, когда этот Apple ID откроет приложение снова.
    if (!chain || sandbox) return { status: 'ignored' };
    return { status: 'waiting', ...billing.keepWaiting(chain, { product: p.id, source: 'appstore', ref, until, trial }) };
  }
  // Подписка по семейному доступу: тариф виден, а кредиты — у того, кто её оформил.
  const family = foreign && tx.inAppOwnershipType === 'FAMILY_SHARED';
  const plan = { until, source: 'appstore', ref, chain, sandbox };
  if (family && chain) { billing.showPlan(installId, p.id, { ...plan, holds: false }); return { status: 'ok', duplicate: true }; }
  const bought = !foreign && reason === 'PURCHASE' && !billing.isCounted(ref);
  // Из аккаунта вышли, а Apple ID на телефоне прежний: подписка остаётся аккаунту, пока её не купили или не восстановили здесь.
  const keeper = chain && !here && !bought && people.hasLeft(installId) ? billing.holderOf(chain) : null;
  const stays = Boolean(keeper) && people.isWallet(keeper);
  const { to, moved, from } = !chain ? { to: installId, moved: false } : stays ? { to: keeper, moved: false } : billing.subscriber(installId, chain, { ref, owner, here, bought });
  if (chain && !sandbox) billing.takeWaiting(to, chain);
  const result = billing.grant(to, p.id, 'appstore', ref, {
    until, trial, sandbox, chain, reason,
    // Apple ID покупателя — для лимитов тестовых покупок.
    appleAccount: sandbox && tx.appTransactionId ? `at:${tx.appTransactionId}` : undefined,
  });
  if (!notified) {
    if (chain) billing.showPlan(installId, p.id, { ...plan, from, holds: to === installId });
    // Номер человека есть и в самой покупке: подарок новичку на следующей установке он второй раз не получит.
    billing.account(installId, '', { person: person || personOf(tx) });
    billing.touch(installId);
  }
  if (result.limited) return { status: 'sandbox' };
  return { status: 'ok', duplicate: result.duplicate, ...(moved ? { moved: true } : {}), ...(sandbox ? { sandbox: true } : {}) };
}

/** The app sends the signed transactions after a purchase and at launch (renewals while the app was closed). */
export function appleSync(installId, body, options) {
  const list = (Array.isArray(body?.transactions) ? body.transactions : []).slice(0, 50);
  return { results: list.map((jws) => { try { return applyAppleTransaction(installId, verifyAppleJWS(jws), options); } catch (error) { return { status: 'error', error: error.message }; } }) };
}

/** App Store Server Notifications V2: renewals arrive even when the app is never opened. */
export function appleNotification(body) {
  const payload = verifyAppleJWS(body?.signedPayload);
  const signed = payload?.data?.signedTransactionInfo;
  if (!signed) return { status: 'ignored' };
  const tx = verifyAppleJWS(signed);
  // Apple returned the money: everything that purchase gave is taken back (also the monthly credits of a yearly plan).
  if (payload.notificationType === 'REFUND' || payload.notificationType === 'REVOKE') return billing.revoke(`as:${tx.transactionId}`, 'appstore');
  // Возврат отменён (REFUND_REVERSED) — редкость: кредиты вернёт поддержка (журнал покажет покупку).
  if (payload.notificationType === 'REFUND_REVERSED') return { status: 'ignored' };
  return applyNotice(tx);
}
/** Продление от App Store — установке, у которой подписка сейчас; новая покупка — той, на которой её сделали. */
export function applyNotice(tx) {
  const chain = chainOf(tx), owner = ownerOf(tx);
  const bought = owner && String(tx.transactionReason || '').toUpperCase() === 'PURCHASE';
  const to = (!bought && chain && billing.holderOf(chain)) || owner;
  return to ? applyAppleTransaction(to, tx, { notified: true }) : { status: 'no-account' };
}
