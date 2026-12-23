// Общее для тестов маршрутов: настоящий сервер на свободном порту со своей временной папкой данных и чистым окружением.
import fs from 'node:fs';
import http from 'node:http';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const ROOT = fileURLToPath(new URL('..', import.meta.url));

export const freePort = () => new Promise((resolve, reject) => {
  const probe = net.createServer().once('error', reject);
  probe.listen(0, '127.0.0.1', () => { const { port } = probe.address(); probe.close(() => resolve(port)); });
});

// Поддельные поставщики ИИ в тестах держат свободное соединение долго, как настоящие. Node по умолчанию закрывает его через
// 5 секунд, и на занятой машине сервер иногда попадал бы запросом в только что закрытое.
const plain = http.createServer;
http.createServer = (...args) => Object.assign(plain(...args), { keepAliveTimeout: 120_000 });

/** Дождаться, пока `ready()` станет правдой, но не дольше `ms`: на занятой машине паузы «на глаз» не хватает. */
export async function until(ready, ms = 10_000) {
  const end = Date.now() + ms;
  while (!ready() && Date.now() < end) await new Promise((resolve) => setTimeout(resolve, 10));
  return Boolean(ready());
}

/** Номер установки для теста: такой же вид, как у приложения (UUID заглавными). */
export const install = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

/**
 * Поднять сервер. `env` — настройки сверх пустых, `files` — что положить в папку данных до запуска (объект — как JSON).
 * Возвращает адрес, папку, журнал, `api` (запрос приложения), `stop` и `restart` (та же папка данных).
 */
export async function startServer(t, { env = {}, files = {} } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'server-'));
  for (const [name, value] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(dir, name)), { recursive: true });
    fs.writeFileSync(path.join(dir, name), typeof value === 'string' || Buffer.isBuffer(value) ? value : JSON.stringify(value));
  }
  const server = { dir, base: '', log: '', child: null };
  const start = async (more = {}) => {
    const port = await freePort();
    const child = spawn(process.execPath, ['src/index.js'], {
      cwd: ROOT, stdio: 'pipe', env: { PATH: process.env.PATH, HOME: process.env.HOME, PORT: String(port), DATA_DIR: dir, ...env, ...more },
    });
    server.child = child;
    server.base = `http://127.0.0.1:${port}`;
    await new Promise((resolve, reject) => {
      const read = (chunk) => { server.log += chunk; if (server.log.includes(`:${port}, AI`)) resolve(); };
      child.stdout.on('data', read);
      child.stderr.on('data', read);
      child.once('exit', (code) => reject(new Error(`сервер не поднялся (${code}): ${server.log}`)));
    });
  };
  server.stop = (signal = 'SIGTERM') => new Promise((resolve) => {
    if (!server.child || server.child.exitCode !== null || server.child.signalCode) return resolve();
    server.child.once('exit', resolve);
    server.child.kill(signal);
  });
  server.restart = async (more) => { await server.stop(); await start(more); };
  /** Запрос приложения: тело — объект (JSON) или готовое; ответ — { status, body, headers }. */
  server.api = async (id, method, address, body, headers = {}) => {
    const raw = body === undefined || typeof body === 'string' || Buffer.isBuffer(body);
    const r = await fetch(server.base + address, {
      method, headers: { ...(id ? { 'X-Install-ID': id } : {}), ...(raw ? {} : { 'Content-Type': 'application/json' }), ...headers },
      body: raw ? body : JSON.stringify(body),
    });
    const data = Buffer.from(await r.arrayBuffer());
    const json = (r.headers.get('content-type') || '').includes('json');
    return { status: r.status, headers: r.headers, body: json ? JSON.parse(data.toString('utf8')) : data };
  };
  t.after(async () => { await server.stop(); fs.rmSync(dir, { recursive: true, force: true }); });
  await start();
  return server;
}
