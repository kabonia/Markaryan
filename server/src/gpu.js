// Связь с сервером видеокарты по SSH. Ключ этого сервера на той стороне может только команды привратника
// (server/gpu/gate.sh): положить кадр или план, запустить задание, узнать статус, забрать готовый файл, убрать задание.
import fs from 'node:fs';
import { spawn } from 'node:child_process';

/** Видеокарта настроена (адрес и ключ — в /etc/smetapro-ai.env). */
export const configured = () => Boolean(process.env.GPU_HOST && process.env.GPU_KEY);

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
    child.on('close', (code) => code === 0 ? resolve(text) : reject(new Error(`gpu ${command.split(' ')[0]}: ${code} ${error.slice(0, 200)}`)));
  });
}

/** Статус задания на видеокарте; не ответила — «неизвестно» (опрос повторится). */
export async function status(id) {
  try { return JSON.parse(await ssh(`status ${id}`, { collect: true })); } catch { return { stage: 'unknown', progress: 0 }; }
}
