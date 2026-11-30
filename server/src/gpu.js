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

/** Одна команда привратника. input — файл на вход, output — файл для ответа, collect — вернуть ответ текстом. */
export function ssh(command, { input, output, collect } = {}) {
  return new Promise((resolve, reject) => {
    const args = ['-i', process.env.GPU_KEY, '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes', '-o', 'ConnectTimeout=20',
      '-o', 'ServerAliveInterval=30', process.env.GPU_HOST, command];
    const child = spawn('ssh', args, { stdio: [input ? 'pipe' : 'ignore', 'pipe', 'pipe'] });
    let text = '', error = '';
    if (input) fs.createReadStream(input).on('error', reject).pipe(child.stdin);
    if (output) child.stdout.pipe(fs.createWriteStream(output));
    else child.stdout.on('data', (d) => { if (collect) text += d; });
    child.stderr.on('data', (d) => { error += d; });
    child.on('error', reject);
    child.on('close', (code) => {
      if (code === 0) { online = true; checkedAt = Date.now(); return resolve(text); }
      if (code === 255) { online = false; checkedAt = Date.now(); }   // ssh: нет связи с видеокартой
      reject(new Error(`gpu ${command.split(' ')[0]}: ${code} ${error.slice(0, 200)}`));
    });
  });
}

/** Статус задания на видеокарте; не ответила — «неизвестно» (опрос повторится). */
export async function status(id) {
  try { return JSON.parse(await ssh(`status ${id}`, { collect: true })); } catch { return { stage: 'unknown', progress: 0 }; }
}
