// server/deploy/login-setup.sh: спросить ключи, вписать их в настройки, перезапустить и прислать пробный код. Сервер и systemd — поддельные.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const SCRIPT = fileURLToPath(new URL('../deploy/login-setup.sh', import.meta.url));

/** `answers` — что человек вводит по порядку. */
async function run(t, answers, { env = 'PORT=PORT\nAPP_TOKEN=tok\nMAIL_PROVIDER=none\nSMS_PROVIDER=none\nLAST=1\n', reply = { id: 'x' }, login = true, senders = [200, { data: [{ id: '1', name: 'Dexatel', channel: 'SMS' }, { id: '2', name: 'StroyPlan', channel: 'EMAIL_OTP' }] }] } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'login-setup-')), asked = [], keys = [];
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const server = http.createServer(async (req, res) => {
    let body = '';
    for await (const chunk of req) body += chunk;
    if (req.url === '/v1/senders') { keys.push(req.headers['x-dexatel-key']); res.writeHead(senders[0], { 'Content-Type': 'application/json' }); res.end(JSON.stringify(senders[1])); return; }
    if (req.url !== '/health') asked.push({ url: req.url, token: req.headers['x-app-token'], body: JSON.parse(body) });
    res.writeHead(reply.error && req.url !== '/health' ? 503 : 200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify(req.url === '/health' ? { ok: true } : reply));
  });
  await new Promise((resolve) => { server.listen(0, '127.0.0.1', resolve); });
  t.after(() => server.close());
  const envFile = path.join(dir, '.env'), bin = path.join(dir, 'bin');
  fs.writeFileSync(envFile, env.replace('PORT=PORT', `PORT=${server.address().port}`), { mode: 0o600 });
  fs.mkdirSync(path.join(dir, 'src')); fs.mkdirSync(bin);
  fs.writeFileSync(path.join(dir, 'src/index.js'), '');
  if (login) fs.writeFileSync(path.join(dir, 'src/login.js'), '');
  fs.writeFileSync(path.join(dir, 'tty'), `${answers.join('\n')}\n`);
  const tool = (name, text) => fs.writeFileSync(path.join(bin, name), `#!/bin/bash\n${text}\n`, { mode: 0o755 });
  tool('docker', 'exit 1');
  tool('systemctl', `case "$1" in cat) echo "EnvironmentFile=${envFile}";; show) echo "${dir}";; restart) echo "$2" >> "${dir}/restarted";; esac`);
  tool('journalctl', 'echo "[mail] поставщик не принял письмо (403)"');
  const child = spawn('bash', [SCRIPT], { env: { PATH: `${bin}:${process.env.PATH}`, HOME: dir, LOGIN_SETUP_TTY: path.join(dir, 'tty'), LOGIN_SETUP_PAUSE: '0.1', DEXATEL_BASE: `http://127.0.0.1:${server.address().port}` } });
  let out = '';
  child.stdout.on('data', (d) => { out += d; }); child.stderr.on('data', (d) => { out += d; });
  const code = await new Promise((resolve) => { child.once('exit', resolve); });
  return { code, out, asked, keys, env: fs.readFileSync(envFile, 'utf8').replace(/^PORT=.*\n/, ''), mode: fs.statSync(envFile).mode & 0o777,
    restarted: fs.existsSync(path.join(dir, 'restarted')), copies: fs.readdirSync(dir).filter((n) => n.startsWith('.env.bak-login-')) };
}

test('login-setup.sh: синтаксис и shellcheck', (t) => {
  assert.equal(spawnSync('bash', ['-n', SCRIPT]).status, 0);
  const has = spawnSync('shellcheck', ['--version']);
  if (has.error || has.status !== 0) { t.diagnostic('shellcheck не установлен'); return; }
  const r = spawnSync('shellcheck', ['-S', 'warning', SCRIPT], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stdout + r.stderr);
});

test('почта и СМС: ключи с любыми знаками — в настройках, остальное цело, на экране ключей нет, пробы ушли', async (t) => {
  const r = await run(t, ['', 're_a|b&c/d', ' code@x.test ', '', 'https://sms.test/v1/messages?a=1&b=2', '{"to":"{phone}","text":"{text}"}', 'X-Api-Key', 'k&|"1', '12-ab.apps.googleusercontent.com', 'me@x.test', '+374 91 234-567']);
  assert.equal(r.code, 0, r.out);
  assert.equal(r.env, 'APP_TOKEN=tok\nLAST=1\nMAIL_PROVIDER=resend\nRESEND_API_KEY=re_a|b&c/d\nMAIL_FROM=СтройПлан 3D <code@x.test>\nSMS_PROVIDER=http\nSMS_URL=https://sms.test/v1/messages?a=1&b=2\n'
    + 'SMS_BODY={"to":"{phone}","text":"{text}"}\nSMS_CONTENT_TYPE=application/json\nSMS_HEADER=X-Api-Key: k&|"1\nGOOGLE_CLIENT_ID=12-ab.apps.googleusercontent.com\n');
  assert.deepEqual([r.mode, r.restarted, r.copies.length], [0o600, true, 1]);
  assert.ok(!r.out.includes('re_a') && !r.out.includes('k&|'), r.out);
  assert.deepEqual(r.asked, [{ email: 'me@x.test' }, { phone: '+37491234567' }].map((body) => ({ url: '/v1/login/code', token: 'tok', body: body.phone ? { ...body, via: 'sms' } : body })));
  assert.match(r.out, /OK: код отправлен\. Проверьте почту/);
});

test('BulkGate: номер и ключ приложения, проба на номер', async (t) => {
  const r = await run(t, ['', '', '12 345', 'tk&|1', 'не номер', '+7 900 123-45-67']);
  assert.equal(r.env, 'APP_TOKEN=tok\nMAIL_PROVIDER=none\nLAST=1\nSMS_PROVIDER=bulkgate\nBULKGATE_ID=12345\nBULKGATE_TOKEN=tk&|1\n');
  assert.ok(!r.out.includes('tk&|1'));
  assert.deepEqual(r.asked.map((a) => a.body), [{ phone: '+79001234567', via: 'sms' }]);
});

test('Dexatel: один ключ на почту и СМС — остальных сервисов не спрашиваем; чужой ключ не записан; можно взять только почту', async (t) => {
  const both = await run(t, ['dx&|1', 'Dexatel', 'StroyPlan', '', 'BuildPlan WA', '', 'me@x.test', '+374 91 234-567', '+374 91 234-568']);
  assert.equal(both.code, 0, both.out);
  assert.equal(both.env, 'APP_TOKEN=tok\nLAST=1\nSMS_PROVIDER=dexatel\nDEXATEL_SENDER=Dexatel\nMAIL_PROVIDER=dexatel\nDEXATEL_MAIL_SENDER=StroyPlan\nDEXATEL_TELEGRAM=1\nDEXATEL_WHATSAPP_SENDER=BuildPlan WA\nDEXATEL_KEY=dx&|1\n');
  assert.deepEqual([both.keys, both.asked.map((a) => a.body)], [['dx&|1'], [{ email: 'me@x.test' }, { phone: '+37491234567', via: 'sms' }, { phone: '+37491234568', via: 'telegram' }]]);
  assert.match(both.out, /Отправители в вашем кабинете: Dexatel, StroyPlan/);
  assert.ok(!both.out.includes('dx&|1') && !/Resend|BulkGate/.test(both.out), both.out);
  const fresh = await run(t, ['dx1', '', '', 'нет', '', '', '', ''], { senders: [200, { pagination: { total: 0 } }] });
  assert.match(fresh.out, /Отправителей в кабинете пока нет[^\n]*Telegram работает и без них/);
  assert.deepEqual([fresh.restarted, fresh.env.includes('DEXATEL_KEY')], [false, false], 'ничего не выбрали — ключ не записан');
  const mail = await run(t, ['dx1', '', 'StroyPlan', 'н', '', '77', 'tk', '', '']);
  assert.equal(mail.env, 'APP_TOKEN=tok\nLAST=1\nMAIL_PROVIDER=dexatel\nDEXATEL_MAIL_SENDER=StroyPlan\nDEXATEL_TELEGRAM=0\nDEXATEL_KEY=dx1\nSMS_PROVIDER=bulkgate\nBULKGATE_ID=77\nBULKGATE_TOKEN=tk\n');
  // Второй раз — дописать одобренного отправителя: ключ прежний, остальное не тронуто, про другие сервисы не спрашиваем.
  const again = await run(t, ['', 'StroyPlan', '', '', '', '', ''], { env: 'PORT=PORT\nMAIL_PROVIDER=dexatel\nDEXATEL_MAIL_SENDER=M\nDEXATEL_TELEGRAM=1\nDEXATEL_WHATSAPP_SENDER=W\nDEXATEL_KEY=dx1\nSMS_PROVIDER=none\n' });
  assert.equal(again.env, 'MAIL_PROVIDER=dexatel\nDEXATEL_MAIL_SENDER=M\nDEXATEL_WHATSAPP_SENDER=W\nSMS_PROVIDER=dexatel\nDEXATEL_SENDER=StroyPlan\nDEXATEL_TELEGRAM=1\nDEXATEL_KEY=dx1\n');
  assert.ok(!/Resend|BulkGate|dx1/.test(again.out), again.out);
  const wrong = await run(t, ['bad', '', '', ''], { senders: [401, { errors: [{ code: 1001 }] }] });
  assert.match(wrong.out, /Ключ Dexatel не подошёл/);
  assert.deepEqual([wrong.env.includes('DEXATEL'), wrong.restarted], [false, false]);
});

test('сервис отказал — причина человеку; всё пропустили — ничего не изменилось; прежний сервер — сначала обновить', async (t) => {
  const refused = await run(t, ['', 're_1', 'code@x.test', '', '', '', 'me@x.test'], { reply: { error: 'Письмо сейчас не отправляется. Попробуйте позже.' } });
  assert.match(refused.out, /НЕ ОТПРАВИЛОСЬ: Письмо сейчас не отправляется[^\n]*\nЧто ответил сервис:\n\[mail\] поставщик не принял письмо \(403\)/);
  const skipped = await run(t, ['', '', '', '']);
  assert.deepEqual([skipped.env, skipped.restarted], ['APP_TOKEN=tok\nMAIL_PROVIDER=none\nSMS_PROVIDER=none\nLAST=1\n', false]);
  const old = await run(t, ['re_1'], { login: false });
  assert.deepEqual([old.code, old.restarted, old.copies.length], [1, false, 0]);
  assert.match(old.out, /Сначала обновите сервер/);
});
