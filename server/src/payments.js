// Payments: ЮKassa (Russia — СБП and cards, autopay for plans, 54‑ФЗ receipts) and the App Store (USA and the rest —
// in‑app purchases paid with Apple Pay / the Apple ID card). Both only add credits through billing.grant (idempotent).
import crypto from 'node:crypto';
import { ApiError, request, readJSON } from './util.js';
import * as billing from './billing.js';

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

/** The payment page sends the account number, e‑mail (for the receipt), product and method; answer — where to pay. */
export async function createYookassa(body) {
  const found = billing.findByCode(body?.code);
  if (!found) throw new ApiError(404, 'Аккаунт не найден. Номер — в приложении: Профиль → «Тарифы и баланс».');
  const p = billing.product(String(body?.product || ''));
  if (!p?.rub) throw new ApiError(400, 'Выберите тариф.');
  // Скрытое (BILLING_HIDDEN) не продаём и на сайте: страница его не показывает, прямой запрос — тоже нет.
  if (!billing.PRODUCTS.some((x) => x.id === p.id) || billing.HIDDEN_PRODUCTS.has(p.id)) throw new ApiError(400, 'Этот тариф сейчас недоступен — выберите другой.');
  const email = String(body?.email || '').trim().slice(0, 120);
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) throw new ApiError(400, 'Укажите почту — на неё придёт чек.');
  const method = body?.method === 'card' ? 'bank_card' : 'sbp';
  const payment = await ykApi('POST', 'payments', {
    amount: { value: p.rub.toFixed(2), currency: 'RUB' },
    capture: true,
    payment_method_data: { type: method },
    confirmation: { type: 'redirect', return_url: returnUrl(body?.origin) },
    description: `${p.title}, аккаунт ${found.account.code}`.slice(0, 128),
    save_payment_method: Boolean(p.plan && yk().recurring),
    receipt: receipt(p, email),
    metadata: { installId: found.installId, product: p.id, email },
  });
  return { id: payment.id, url: payment.confirmation?.confirmation_url };
}

/** Applies a payment after checking it with ЮKassa itself (the webhook body is never trusted on its own). */
export async function applyYookassa(paymentId) {
  const payment = await ykApi('GET', `payments/${encodeURIComponent(paymentId)}`);
  if (payment.status !== 'succeeded' || !payment.paid) return { status: payment.status };
  const { installId, product, email } = payment.metadata || {};
  if (!installId || !product) return { status: 'ignored' };
  const result = billing.grant(installId, product, 'yookassa', `yk:${payment.id}`);
  if (payment.payment_method?.saved && billing.product(product)?.plan) {
    const card = payment.payment_method.card;
    billing.setPaymentMethod(installId, { id: payment.payment_method.id, product, email, title: card ? `${card.card_type || 'Карта'} •${card.last4}` : 'СБП' });
  }
  return { status: 'succeeded', duplicate: result.duplicate };
}

export async function yookassaWebhook(body) {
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
  return applyYookassa(id);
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
const bundleIds = () => String(process.env.APPLE_BUNDLE_ID || 'com.sochiart.markaryan').split(',').map((s) => s.trim()).filter(Boolean);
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

/** Бесплатный пробный период подписки (вводное предложение FREE_TRIAL): денег нет — кредиты только на пробу. */
export const isFreeTrial = (tx) => tx?.offerDiscountType === 'FREE_TRIAL' || (Number(tx?.offerType) === 1 && Number(tx?.price) === 0);

/**
 * One App Store transaction → credits (and the plan until its expiry). Each renewal is a new transaction id.
 * Отозванная (возврат денег) — забрать всё, что она дала; переход на подписку выше — забрать неиспользованную часть
 * старой (Apple вернул за неё деньги).
 */
/**
 * Тестовые покупки (среда Sandbox: проверка Apple, TestFlight, Xcode) денег не приносят. Проверяющий Apple покупает
 * именно в Sandbox против боевого сервера, поэтому они засчитываются — с пометкой sandbox, без выручки и с потолками
 * (billing.grantSandbox). Засчитываются только привязанные к номеру установки (appAccountToken — приложение ставит его
 * всегда): потолки считаются по этому номеру. APPLE_ALLOW_SANDBOX=1 — как настоящие (только тестовый сервер!).
 */
export const sandboxAllowed = () => process.env.APPLE_ALLOW_SANDBOX === '1';
const isSandbox = (tx) => String(tx?.environment || '').toLowerCase() === 'sandbox';

export function applyAppleTransaction(installId, tx) {
  if (!ourBundle(tx.bundleId)) throw new ApiError(400, 'Покупка из другого приложения.');
  const sandbox = isSandbox(tx) && !sandboxAllowed();
  if (tx.appAccountToken && tx.appAccountToken.toLowerCase() !== String(installId).toLowerCase()) throw new ApiError(403, 'Покупка другого аккаунта.');
  if (tx.revocationDate) {
    if (tx.isUpgraded && tx.expiresDate && tx.purchaseDate) {
      const unused = (tx.expiresDate - tx.revocationDate) / Math.max(1, tx.expiresDate - tx.purchaseDate);
      return billing.revoke(`as:${tx.transactionId}`, 'appstore', { fraction: unused });
    }
    return billing.revoke(`as:${tx.transactionId}`, 'appstore');
  }
  if (tx.expiresDate && tx.expiresDate < Date.now()) return { status: 'expired' };
  const p = billing.product(tx.productId);
  if (!p) return { status: 'unknown-product' };
  if (sandbox && !tx.appAccountToken) return { status: 'sandbox' };
  const result = billing.grant(installId, p.id, 'appstore', `as:${tx.transactionId}`, {
    until: tx.expiresDate ? new Date(tx.expiresDate).toISOString() : undefined, trial: Boolean(p.plan) && isFreeTrial(tx), sandbox,
    chain: tx.originalTransactionId ? `as:${tx.originalTransactionId}` : undefined,
    // Продление или новая покупка — по признаку Apple; Apple ID покупателя — для лимитов тестовых покупок.
    reason: typeof tx.transactionReason === 'string' ? tx.transactionReason.toUpperCase() : undefined,
    appleAccount: sandbox && tx.appTransactionId ? `at:${tx.appTransactionId}` : undefined,
  });
  if (result.limited) return { status: 'sandbox' };
  return { status: 'ok', duplicate: result.duplicate, ...(sandbox ? { sandbox: true } : {}) };
}

/** The app sends the signed transactions after a purchase and at launch (renewals while the app was closed). */
export function appleSync(installId, body) {
  const list = (Array.isArray(body?.transactions) ? body.transactions : []).slice(0, 50);
  return { results: list.map((jws) => { try { return applyAppleTransaction(installId, verifyAppleJWS(jws)); } catch (error) { return { status: 'error', error: error.message }; } }) };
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
  if (!tx.appAccountToken) return { status: 'no-account' };
  return applyAppleTransaction(tx.appAccountToken.toUpperCase(), tx);
}
