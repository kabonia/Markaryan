// Образ Docker (server/Dockerfile): в нём есть всё, что нужно серверу и недельному сбору цен, и сервер слушает не только
// самого себя — иначе после обновления контейнер жив, а достучаться до него нельзя ни прокси, ни скрипту обновления.
// Docker для проверки не нужен: «образ» — папка, в которую попадает ровно то, что перечисляет Dockerfile.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const ROOT = fileURLToPath(new URL('..', import.meta.url));
const lines = fs.readFileSync(path.join(ROOT, 'Dockerfile'), 'utf8').replace(/\\\n/g, ' ').split('\n').map((line) => line.trim());
const settings = Object.fromEntries(lines.filter((line) => line.startsWith('ENV ')).flatMap((line) => line.slice(4).trim().split(/\s+/)).map((pair) => { const at = pair.indexOf('='); return [pair.slice(0, at), pair.slice(at + 1)]; }));
const freePort = () => new Promise((resolve) => { const probe = net.createServer(); probe.listen(0, '127.0.0.1', () => { const { port } = probe.address(); probe.close(() => resolve(port)); }); });

/** Папка «образа»: только то, что копирует Dockerfile. */
function image(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'image-'));
  // Сервер сначала останавливается: папку, в которую он ещё пишет, не удалить.
  t.after(async () => {
    if (t.server && t.server.exitCode === null) await new Promise((resolve) => { t.server.once('exit', resolve); t.server.kill('SIGKILL'); });
    fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5 });
  });
  for (const line of lines.filter((l) => l.startsWith('COPY '))) {
    const [from, to] = line.slice(5).trim().split(/\s+/);
    assert.ok(fs.existsSync(path.join(ROOT, from)), `в папке server нет «${from}» из Dockerfile`);
    // «COPY файл ./» — в папку под своим именем, «COPY папка ./папка» — содержимое в эту папку.
    fs.cpSync(path.join(ROOT, from), path.join(dir, to, to.endsWith('/') ? path.basename(from) : ''), { recursive: true });
  }
  return dir;
}

test('образ: сервер поднимается из файлов Dockerfile, слушает все адреса, страницы и цены на месте', async (t) => {
  assert.equal(settings.HOST, '0.0.0.0', 'без HOST=0.0.0.0 сервер в контейнере слышит только сам себя');
  const dir = image(t), port = await freePort();
  // Только настройки образа, порт и временная папка данных: ни ключей, ни чужих настроек с этой машины.
  const child = spawn(process.execPath, ['src/index.js'], { cwd: dir, env: { PATH: process.env.PATH, HOST: settings.HOST, NODE_ENV: settings.NODE_ENV, PORT: String(port), DATA_DIR: path.join(dir, 'data') } });
  t.server = child;
  let log = '';
  await new Promise((resolve, reject) => {
    const read = (chunk) => { log += chunk; if (log.includes(`0.0.0.0:${port}, AI`)) resolve(); };
    child.stdout.on('data', read); child.stderr.on('data', read);
    child.once('exit', (code) => reject(new Error(`сервер не поднялся (${code}): ${log}`)));
  });
  const get = async (address) => { const r = await fetch(`http://127.0.0.1:${port}${address}`); return { status: r.status, text: await r.text() }; };
  assert.equal((await get('/health')).status, 200);
  for (const page of ['/privacy', '/support', '/pay']) assert.equal((await get(page)).status, 200, page);
  const book = JSON.parse((await get(`/v1/market/price-book?city=${encodeURIComponent('Сочи')}`)).text);
  assert.ok(JSON.stringify(book).length > 1000, 'прайс города лежит в образе');
  assert.doesNotMatch(log, /ENOENT|Cannot find/);
});

test('образ: скрипты, которые запускают службы и памятка, в нём есть и читаются', (t) => {
  const dir = image(t);
  const memo = fs.readFileSync(path.join(ROOT, 'deploy/update.sh'), 'utf8') + fs.readFileSync(path.join(ROOT, 'deploy/artstroy-house-prices.service'), 'utf8') + fs.readFileSync(path.join(ROOT, 'deploy/artstroy-prices.service'), 'utf8');
  const scripts = [...new Set([...memo.matchAll(/scripts\/[\w-]+\.(?:mjs|js)/g)].map((m) => m[0]))];
  assert.ok(scripts.length >= 2, scripts.join(' '));
  for (const script of scripts) {
    const check = spawnSync(process.execPath, ['--check', path.join(dir, script)], { encoding: 'utf8' });
    assert.equal(check.status, 0, `${script}: ${check.stderr}`);
  }
});
