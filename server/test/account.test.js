import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'account-'));
process.env.BILLING_ENABLED = '1';
process.env.SUPPORT_POLL = 'off';
delete process.env.TELEGRAM_BOT_TOKEN;
const billing = await import('../src/billing.js');
const support = await import('../src/support.js');
const tenders = await import('../src/tenders.js');
const account = await import('../src/account.js');
const ME = '00000000-0000-4000-8000-00000000ace1', OTHER = '00000000-0000-4000-8000-00000000ace2';

test('удаление аккаунта: баланс, обращения и тендеры установки удалены, покупки — обезличенно, чужое не тронуто', async () => {
  billing.reset(); support.reset();
  billing.grant(ME, 'credits_100', 'yookassa', 'yk:acc-1');
  billing.grant(OTHER, 'credits_100', 'yookassa', 'yk:acc-2');
  await support.create(ME, { topic: 'other', text: 'Мой номер 89161234567' });
  await support.create(OTHER, { topic: 'other', text: 'Чужое обращение' });
  const mine = tenders.create(ME, { title: 'Плитка', city: 'Тула', lines: [{ name: 'Плитка', unit: 'м²', quantity: 5 }] });
  tenders.create(OTHER, { title: 'Окна', city: 'Тула', lines: [{ name: 'Окно', unit: 'шт', quantity: 2 }] });

  const result = account.erase(ME);
  assert.equal(result.ok, true);
  assert.equal(result.removed.support, 1);
  assert.equal(result.removed.tenders, 1);
  assert.equal(result.removed.billing, true);

  assert.deepEqual(support.list(ME).tickets, []);
  assert.equal(support.list(OTHER).tickets.length, 1);
  assert.deepEqual(tenders.list(ME).tenders, []);
  assert.equal(tenders.list(OTHER).tenders.length, 1);
  assert.throws(() => tenders.get(ME, mine.id), (e) => e.status === 404);
  // Номер установки больше нигде не встречается — ни в балансе, ни в журнале операций.
  for (const f of ['billing.json', 'billing-ledger.log', 'support.json']) {
    assert.ok(!fs.readFileSync(path.join(config.dataDir, f), 'utf8').includes(ME), f);
  }
  assert.ok(fs.readFileSync(path.join(config.dataDir, 'billing-ledger.log'), 'utf8').includes(OTHER));
  // Новый аккаунт после удаления — с нуля (подарок за установку — как новому).
  billing.reload();
  assert.equal(billing.account(OTHER).credits >= 100, true);
});
