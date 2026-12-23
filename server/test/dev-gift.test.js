// Подарок разработчикам: 1000 кредитов один раз на установку за раздачу — по списку DEV_INSTALL_IDS (номер установки или
// аккаунта) или, при DEV_GIFT=on, сборке TestFlight с подписанной Apple AppTransaction среды Sandbox и сессией App Attest.
// Заголовку X-App-Channel не верим.
import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn, execFileSync } from 'node:child_process';
import { freePort } from './with-server.js';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'dev-gift-'));
const billing = await import('../src/billing.js');
const payments = await import('../src/payments.js');
const ID = (n) => `00000000-0000-4000-9000-${String(n).padStart(12, '0')}`;
const ledger = () => path.join(config.dataDir, 'billing-ledger.log');
const DEV_ENV = ['DEV_GIFT', 'DEV_GIFT_CREDITS', 'DEV_GIFT_REF', 'DEV_INSTALL_IDS', 'DEV_GIFT_MAX', 'DEV_GIFT_PER_IP', 'DEV_GIFT_TESTFLIGHT_CREDITS'];
const fresh = (env = {}) => {
  billing.reset();
  fs.rmSync(ledger(), { force: true });
  for (const key of DEV_ENV) delete process.env[key];
  Object.assign(process.env, env);
};
test.after(() => { for (const key of DEV_ENV) delete process.env[key]; fs.rmSync(config.dataDir, { recursive: true, force: true }); });

// Своя цепочка «как у Apple»: корень → промежуточный → лист (подпись JWS ES256).
const ca = (() => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dev-gift-ca-'));
  const sh = (args) => execFileSync('openssl', args, { cwd: dir, stdio: 'pipe' });
  for (const name of ['root', 'mid', 'leaf']) sh(['ecparam', '-name', 'prime256v1', '-genkey', '-noout', '-out', `${name}.key`]);
  sh(['req', '-new', '-x509', '-key', 'root.key', '-subj', '/CN=Root', '-days', '30', '-out', 'root.pem']);
  fs.writeFileSync(path.join(dir, 'ca.ext'), 'basicConstraints=critical,CA:TRUE\n1.2.840.113635.100.6.2.1=DER:05:00\n');
  fs.writeFileSync(path.join(dir, 'leaf.ext'), 'basicConstraints=critical,CA:FALSE\n1.2.840.113635.100.6.11.1=DER:05:00\n');
  sh(['req', '-new', '-key', 'mid.key', '-subj', '/CN=Mid', '-out', 'mid.csr']);
  sh(['x509', '-req', '-in', 'mid.csr', '-CA', 'root.pem', '-CAkey', 'root.key', '-CAcreateserial', '-days', '30', '-extfile', 'ca.ext', '-out', 'mid.pem']);
  sh(['req', '-new', '-key', 'leaf.key', '-subj', '/CN=Leaf', '-out', 'leaf.csr']);
  sh(['x509', '-req', '-in', 'leaf.csr', '-CA', 'mid.pem', '-CAkey', 'mid.key', '-CAcreateserial', '-days', '30', '-extfile', 'leaf.ext', '-out', 'leaf.pem']);
  const der = (name) => new crypto.X509Certificate(fs.readFileSync(path.join(dir, `${name}.pem`))).raw.toString('base64');
  const fingerprint = new crypto.X509Certificate(fs.readFileSync(path.join(dir, 'root.pem'))).fingerprint256;
  const head = Buffer.from(JSON.stringify({ alg: 'ES256', x5c: [der('leaf'), der('mid'), der('root')] })).toString('base64url');
  const key = fs.readFileSync(path.join(dir, 'leaf.key'));
  fs.rmSync(dir, { recursive: true, force: true });
  const sign = (payload) => {
    const body = Buffer.from(JSON.stringify(payload)).toString('base64url');
    return `${head}.${body}.${crypto.sign('sha256', Buffer.from(`${head}.${body}`), { key, dsaEncoding: 'ieee-p1363' }).toString('base64url')}`;
  };
  return { sign, options: { rootFingerprint: fingerprint } };
})();
const appTx = (fields = {}) => ({ bundleId: 'com.sochiart.markaryan', receiptType: 'Sandbox', appTransactionId: '705000000000001', originalPurchaseDate: 1764000000000, ...fields });
const proofOf = (fields) => payments.testflightProof(ca.sign(appTx(fields)), ca.options);

test('номер из DEV_INSTALL_IDS получает 1000 один раз, без заголовка и сессии; в истории — пополнение «Подарок разработчикам»', () => {
  fresh({ DEV_INSTALL_IDS: ` ${ID(9)}, ${ID(1)} ` });
  const before = billing.account(ID(1)).credits;
  const freeBefore = billing.account(ID(1)).freeRub;
  const me = billing.me(ID(1));
  assert.equal(me.devGift, 1000);
  assert.equal(me.credits, before + 1000);
  assert.equal(billing.account(ID(1)).freeRub, Math.round((freeBefore + 1000 * billing.CREDIT_FLOOR_RUB) * 100) / 100);
  // Повторно (и много раз подряд) — ничего.
  for (let i = 0; i < 5; i++) assert.equal(billing.devGift(ID(1), {}), 0);
  assert.equal(billing.me(ID(1)).devGift, undefined);
  assert.equal(billing.account(ID(1)).credits, before + 1000);
  const { operations, month, balance } = billing.operations(ID(1));
  const rows = operations.filter((r) => r.kind === 'dev');
  assert.equal(rows.length, 1);
  assert.equal(rows[0].type, 'topup');
  assert.equal(rows[0].title, 'Подарок разработчикам');
  assert.equal(rows[0].titleEn, 'Developer gift');
  assert.equal(rows[0].credits, 1000);
  assert.equal(rows[0].status, 'done');
  assert.ok(month.added >= 1000);
  assert.equal(balance, before + 1000);
  // Кого нет в списке — без подарка.
  assert.equal(billing.devGift(ID(2), {}), 0);
  // В списке можно указать номер аккаунта из приложения (SP-XXXX-XXXX), в любом регистре.
  process.env.DEV_INSTALL_IDS = billing.codeFor(ID(2)).toLowerCase();
  assert.equal(billing.devGift(ID(2)), 1000);
});

test('TestFlight (DEV_GIFT=on): подписанная AppTransaction среды Sandbox — один раз; App Store, чужое приложение, подделка — ничего', () => {
  fresh({ DEV_GIFT: 'on' });
  const proof = proofOf();
  assert.deepEqual(proof, { channel: 'testflight', id: 'at:705000000000001' });
  assert.equal(billing.devGift(ID(3), { proof }), 100);
  assert.equal(billing.devGift(ID(3), { proof }), 0);
  // Та же AppTransaction с другой установки (новый номер, новая сессия) — не даём: один Apple ID — один подарок за раздачу.
  assert.equal(billing.devGift(ID(4), { proof }), 0);
  assert.equal(billing.devGift(ID(4), { proof: proofOf({ appTransactionId: '705000000000002' }) }), 100);
  // Без appTransactionId — по дате первой установки на Apple ID.
  assert.deepEqual(proofOf({ appTransactionId: undefined }), { channel: 'testflight', id: 'at:1764000000000' });
  // App Store (Production), Xcode, чужое приложение, подпись не от Apple, мусор — нет доказательства.
  assert.equal(proofOf({ receiptType: 'Production' }), null);
  assert.equal(proofOf({ receiptType: 'Xcode' }), null);
  assert.equal(proofOf({ bundleId: 'com.other.app' }), null);
  assert.equal(payments.testflightProof(ca.sign(appTx())), null, 'нужен настоящий корень Apple');
  assert.equal(payments.testflightProof('a.b.c', ca.options), null);
  assert.equal(payments.testflightProof(undefined, ca.options), null);
  // Заявленный канал без доказательства — ничего.
  assert.equal(billing.devGift(ID(5), { proof: { channel: 'xcode', id: 'x' } }), 0);
  assert.equal(billing.devGift(ID(5), { proof: null }), 0);
  assert.equal(billing.account(ID(5)).devGifts, undefined);
});

test('по умолчанию (DEV_GIFT не задан) — только список; TestFlight (on) — не больше 100; list — только список; лимиты на адрес и на раздачу', () => {
  fresh();
  assert.equal(billing.devGiftMode(), 'list');
  assert.equal(billing.devGift(ID(10), { proof: proofOf() }), 0, 'по умолчанию TestFlight без списка — ничего');
  process.env.DEV_GIFT = 'list';
  assert.equal(billing.devGift(ID(10), { proof: proofOf() }), 0);
  process.env.DEV_GIFT = 'on';
  process.env.DEV_GIFT_PER_IP = '2';
  process.env.DEV_GIFT_MAX = '3';
  const tx = (n) => proofOf({ appTransactionId: String(800 + n) });
  assert.equal(billing.devGift(ID(11), { proof: tx(11), ip: '1.1.1.1' }), 100);
  assert.equal(billing.devGift(ID(12), { proof: tx(12), ip: '1.1.1.1' }), 100);
  assert.equal(billing.devGift(ID(13), { proof: tx(13), ip: '1.1.1.1' }), 0, 'не больше DEV_GIFT_PER_IP с адреса');
  assert.equal(billing.devGift(ID(13), { proof: tx(13), ip: '2.2.2.2' }), 100);
  assert.equal(billing.devGift(ID(14), { proof: tx(14), ip: '3.3.3.3' }), 0, 'не больше DEV_GIFT_MAX на раздачу');
  // Список — без лимитов.
  process.env.DEV_INSTALL_IDS = ID(15);
  assert.equal(billing.devGift(ID(15), { ip: '1.1.1.1' }), 1000);
});

test('новая метка раздачи DEV_GIFT_REF — ещё раз; сумма из DEV_GIFT_CREDITS; DEV_GIFT=off и list', () => {
  fresh({ DEV_INSTALL_IDS: ID(7), DEV_GIFT: 'on' });
  const proof = proofOf();
  assert.equal(billing.devGift(ID(7)), 1000);
  assert.equal(billing.devGift(ID(8), { proof }), 100);
  process.env.DEV_GIFT_REF = 'dev-300-2';
  process.env.DEV_GIFT_CREDITS = '300';
  assert.equal(billing.devGift(ID(7)), 300);
  assert.equal(billing.devGift(ID(7)), 0);
  assert.equal(billing.devGift(ID(8), { proof }), 100, 'новая раздача — та же AppTransaction снова');
  assert.deepEqual(billing.account(ID(7)).devGifts, ['testers-1000-2026-12', 'dev-300-2']);
  // Выключатель.
  process.env.DEV_GIFT_REF = 'dev-500-3';
  process.env.DEV_GIFT = 'off';
  assert.equal(billing.devGift(ID(7)), 0);
  assert.equal(billing.devGift(ID(8), { proof }), 0);
  assert.equal(billing.me(ID(7)).devGift, undefined);
  // Только по списку: TestFlight не действует.
  process.env.DEV_GIFT = 'list';
  assert.equal(billing.devGift(ID(8), { proof }), 0);
  assert.equal(billing.devGift(ID(7)), 300);
  // Записано в аккаунте — переживает перезапуск (читаем файл заново).
  billing.flush();
  const saved = JSON.parse(fs.readFileSync(path.join(config.dataDir, 'billing.json'), 'utf8'));
  assert.deepEqual(saved.accounts[ID(7)].devGifts, ['testers-1000-2026-12', 'dev-300-2', 'dev-500-3']);
  // Кому из тестировщиков уже подарили — отпечатком, а не номером Apple.
  assert.deepEqual(Object.values(saved.devGift['testers-1000-2026-12'].ids), [ID(8)]);
  assert.equal(JSON.stringify(saved).includes('705000000000001'), false);
});

test('сервер: /v1/billing/me — X-App-Channel с сессией App Attest подарка не даёт; список — даёт', async (t) => {
  fresh();
  const PORT = await freePort();
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dev-gift-http-'));
  const SECRET = 'dev-gift-test-secret';
  const listed = '0123456789abcdef0004';
  const child = spawn(process.execPath, ['src/index.js'], {
    env: { ...process.env, PORT: String(PORT), DATA_DIR: dir, ATTEST_MODE: 'off', ATTEST_SECRET: SECRET, DEV_GIFT: 'on', DEV_INSTALL_IDS: listed, GIGACHAT_AUTH_KEY: '', YANDEX_API_KEY: '', OPENROUTER_API_KEY: '', APP_TOKEN: '' },
    stdio: 'pipe',
  });
  t.after(() => { child.kill('SIGKILL'); fs.rmSync(dir, { recursive: true, force: true }); });
  await new Promise((resolve) => child.stdout.once('data', resolve));
  // Сессия как у attest.js: installId.exp.keyHash.HMAC.
  const session = (installId) => {
    const body = `${installId}.${Math.floor(Date.now() / 1000) + 3600}.testkey`;
    return `${body}.${crypto.createHmac('sha256', SECRET).update(body).digest('base64url')}`;
  };
  const me = async (installId, extra = {}) => (await fetch(`http://127.0.0.1:${PORT}/v1/billing/me`, { headers: { 'X-Install-ID': installId, ...extra } })).json();
  const customer = '0123456789abcdef0003';
  // App Store через прокси переписал канал: сессия настоящая, но доказательства TestFlight нет.
  for (const channel of ['testflight', 'xcode', 'appstore']) assert.equal((await me(customer, { 'X-App-Channel': channel, 'X-App-Session': session(customer) })).devGift, undefined);
  // AppTransaction, подписанная не Apple, — тоже нет.
  assert.equal((await me(customer, { 'X-App-Channel': 'testflight', 'X-App-Session': session(customer), 'X-App-Transaction': ca.sign(appTx()) })).devGift, undefined);
  const first = await me(listed);
  assert.equal(first.devGift, 1000);
  const again = await me(listed);
  assert.equal(again.devGift, undefined);
  assert.equal(again.credits, first.credits);
  const history = await (await fetch(`http://127.0.0.1:${PORT}/v1/billing/history`, { headers: { 'X-Install-ID': listed } })).json();
  assert.equal(history.operations.filter((r) => r.kind === 'dev').length, 1);
});
