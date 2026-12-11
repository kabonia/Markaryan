// Связь с сервером видеокарты по SSH. Ключ этого сервера на той стороне может только команды привратника
// (server/gpu/gate.sh): положить кадр или план, запустить задание, узнать статус, забрать готовый файл, убрать задание.
import fs from 'node:fs';
import net from 'node:net';
import { spawn } from 'node:child_process';

/** Видеокарта настроена (адрес и ключ — в /etc/smetapro-ai.env). */
export const configured = () => Boolean(process.env.GPU_HOST && process.env.GPU_KEY);

// MARK: Видеокарта на связи? Раз в минуту — проверка порта SSH (без входа). Не на связи — приложение
// не предлагает функции видеокарты, вместо того чтобы показывать ошибку после ожидания.

let online = true;
let checkedAt = 0;
let probe = null;

function host() {
  const value = String(process.env.GPU_HOST || '');
  return value.includes('@') ? value.split('@').pop() : value;
}

function check() {
  if (probe || !configured()) return probe;
  probe = new Promise((resolve) => {
    const socket = net.connect({ host: host(), port: 22, timeout: 5000 });
    const done = (ok) => { socket.destroy(); online = ok; checkedAt = Date.now(); probe = null; resolve(ok); };
    socket.once('connect', () => done(true));
    socket.once('timeout', () => done(false));
    socket.once('error', () => done(false));
  });
  return probe;
}

/** Видеокарта настроена и недавно отвечала. Проверка — в фоне, не чаще раза в минуту. */
export function healthy() {
  if (!configured()) return false;
  if (Date.now() - checkedAt > 60_000) check();
  return online;
}

if (configured() && process.env.NODE_ENV !== 'test') {
  check();
  setInterval(check, 60_000).unref();
}

/** Сколько ждать команду привратника: файлы — до 10 минут, остальное — 2 минуты (зависшая команда не держит очередь). */
export const sshTimeoutMs = ({ input, output } = {}) => (input || output ? 10 * 60_000 : 2 * 60_000);

/**
 * Одна команда привратника. input — файл на вход, output — файл для ответа, collect — вернуть ответ текстом.
 * `timeoutMs` — общий срок команды: дольше — ssh завершается и команда падает с «timeout» (раньше зависшая команда
 * останавливала всю очередь видеокарты навсегда).
 */
export function ssh(command, { input, output, collect, timeoutMs } = {}) {
  return new Promise((resolve, reject) => {
    const args = ['-i', process.env.GPU_KEY, '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes', '-o', 'ConnectTimeout=20',
      '-o', 'ServerAliveInterval=30', '-o', 'ServerAliveCountMax=3', process.env.GPU_HOST, command];
    const child = spawn('ssh', args, { stdio: [input ? 'pipe' : 'ignore', 'pipe', 'pipe'] });
    let timedOut = false;
    // Срок вышел — ответ сразу, не дожидаясь, пока закроются потоки (их может держать дочерний процесс ssh).
    const timer = setTimeout(() => {
      timedOut = true;
      child.kill('SIGKILL');
      child.stdout?.destroy();
      child.stderr?.destroy();
      reject(new Error(`gpu ${command.split(' ')[0]}: timeout`));
    }, timeoutMs ?? sshTimeoutMs({ input, output }));
    timer.unref?.();
    let text = '', error = '';
    // Ошибки файлов и труб (диск полон, EPIPE, файл удалён) — отказ этого задания, а не падение всего сервера.
    if (input) {
      child.stdin.on('error', (failure) => { if (failure.code !== 'EPIPE') reject(failure); });
      fs.createReadStream(input).on('error', reject).pipe(child.stdin);
    }
    let written = Promise.resolve();
    if (output) {
      const sink = fs.createWriteStream(output);
      written = new Promise((done, fail) => { sink.on('finish', done); sink.on('error', fail); });
      written.catch(reject);
      child.stdout.pipe(sink);
    } else child.stdout.on('data', (d) => { if (collect) text += d; });
    child.stderr.on('data', (d) => { error += d; });
    child.on('error', (failure) => { clearTimeout(timer); reject(failure); });
    child.on('close', (code) => {
      clearTimeout(timer);
      if (timedOut) return undefined;
      // Ответ — только когда файл результата дописан до конца (а не по закрытию ssh).
      if (code === 0) { online = true; checkedAt = Date.now(); return written.then(() => resolve(text), reject); }
      if (code === 255) { online = false; checkedAt = Date.now(); }   // ssh: нет связи с видеокартой
      reject(new Error(`gpu ${command.split(' ')[0]}: ${code} ${error.slice(0, 200)}`));
    });
  });
}

/** Статус задания на видеокарте; не ответила — «неизвестно» (опрос повторится). */
export async function status(id) {
  try { return JSON.parse(await ssh(`status ${id}`, { collect: true, timeoutMs: 60_000 })); } catch { return { stage: 'unknown', progress: 0 }; }
}
