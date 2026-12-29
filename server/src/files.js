// Файлы данных: запись целиком (обрыв посреди записи не оставит половину файла), копия раз в сутки и чтение повреждённого
// файла из неё, переписывание больших журналов, не останавливая сервер.
import fs from 'node:fs';
import path from 'node:path';

/** Файл — либо прежний, либо новый целиком. `data` — объект (JSON), строка или байты. Папка должна быть: удалённую не создаём. */
export function writeWhole(file, data) {
  fs.writeFileSync(`${file}.tmp`, typeof data === 'string' || Buffer.isBuffer(data) ? data : JSON.stringify(data));
  fs.renameSync(`${file}.tmp`, file);
}

const unsaved = new Map(); // что писали → последняя запись, которая не удалась
/**
 * Запись, без которой работа не должна обрываться (ход и итог оплаченного задания): не вышла — кончилось место — ещё раз через
 * минуту, пока не получится. `key` — что пишем: новая запись того же заменяет прежнюю.
 */
export function surely(key, write) {
  try { write(); unsaved.delete(key); } catch (error) {
    console.error(`[files] ${key} не записалось:`, error.message);
    const waiting = unsaved.has(key);
    unsaved.set(key, write);
    if (!waiting) setTimeout(() => { const last = unsaved.get(key); unsaved.delete(key); if (last) surely(key, last); }, 60_000).unref();
  }
}

/** Содержимое папки; нет папки — пусто. */
export const namesIn = (dir) => { try { return fs.readdirSync(dir); } catch { return []; } };

// ---------- копии ----------

const KEEP_COPIES = 3;
const copiedOn = new Map(); // файл → день последней копии
/** Копии файла, свежие первыми: `имя.copy-2026-12-23`. */
const copiesOf = (file) => namesIn(path.dirname(file)).filter((name) => name.startsWith(`${path.basename(file)}.copy-`)).sort().reverse().map((name) => path.join(path.dirname(file), name));
/** Раз в сутки, перед перезаписью: файл, каким он был. Время копии — время самого файла. */
export function keepCopy(file) {
  const day = new Date().toISOString().slice(0, 10);
  if (copiedOn.get(file) === day) return;
  copiedOn.set(file, day);
  try {
    const st = fs.statSync(file, { throwIfNoEntry: false }), copy = `${file}.copy-${day}`;
    if (!st || fs.existsSync(copy)) return;
    fs.copyFileSync(file, `${copy}.tmp`);
    fs.utimesSync(`${copy}.tmp`, st.atime, st.mtime);
    fs.renameSync(`${copy}.tmp`, copy);
    for (const old of copiesOf(file).slice(KEEP_COPIES)) fs.rmSync(old, { force: true });
  } catch (error) { console.warn(`[files] копия ${path.basename(file)}:`, error.message); }
}
/** Человек удалил свои данные: в прежних копиях они ещё есть. Вместо них — одна, с нынешнего файла. */
export function renewCopies(file) {
  for (const copy of copiesOf(file)) fs.rmSync(copy, { force: true });
  copiedOn.delete(file);
  keepCopy(file);
}
/**
 * Файл с состоянием: { state }. Нет ни его, ни копий — пустое состояние. Повреждён или пропал — последняя исправная копия
 * (`from` — её время, null — исправной не нашлось); повреждённый откладывается рядом (`имя.damaged-…`): следующая запись его не
 * затрёт. Не читается диск — ошибка: пустое состояние вместо настоящего хуже остановки.
 */
export function readState(file, empty = {}) {
  const parse = (text) => { const value = JSON.parse(text); if (!value || typeof value !== 'object') throw new Error('не объект'); return value; };
  const name = path.basename(file);
  let text = null;
  try { text = fs.readFileSync(file, 'utf8'); } catch (error) { if (error.code !== 'ENOENT') throw error; }
  if (text === null) {
    if (!copiesOf(file).length) return { state: empty };
    console.error(`[files] ${name} пропал`);
  } else {
    try { return { state: parse(text) }; } catch { /* повреждён */ }
    const aside = `${name}.damaged-${new Date().toISOString().replace(/[:.]/g, '-')}`;
    fs.renameSync(file, path.join(path.dirname(file), aside));
    console.error(`[files] ${name} повреждён, отложен: ${aside}`);
  }
  for (const copy of copiesOf(file)) {
    try {
      const data = fs.readFileSync(copy, 'utf8'), state = parse(data), from = fs.statSync(copy).mtimeMs;
      writeWhole(file, data);
      console.error(`[files] ${name}: взята копия ${path.basename(copy)}, данные на ${new Date(from).toISOString()}`);
      return { state, from };
    } catch { /* и эта не читается */ }
  }
  console.error(`[files] ${name}: исправной копии нет, начинаем с пустого`);
  return { state: empty, from: null };
}

// ---------- журналы ----------

/** Журнал больше `max` байт — оставить последнюю половину предела, целыми строками. */
export function trimLog(file, max) {
  const size = fs.statSync(file, { throwIfNoEntry: false })?.size ?? 0;
  if (size <= max) return;
  const keep = Math.floor(max / 2), tail = Buffer.alloc(keep), fd = fs.openSync(file, 'r');
  try { fs.readSync(fd, tail, 0, keep, size - keep); } finally { fs.closeSync(fd); }
  writeWhole(file, tail.subarray(tail.indexOf(0x0a) + 1));
}

/**
 * Переписать журнал построчно: `change(строка)` — новая строка, null — выбросить. Кусками, пропуская вперёд остальные
 * запросы; что дописали за это время — последним шагом, в одном такте с заменой файла: ни одна строка не теряется.
 */
export function rewriteLog(file, change) {
  // По одному: два переписывания сразу потеряли бы строки друг друга.
  const job = turn.then(() => rewrite(file, change));
  turn = job.catch(() => {});
  return job;
}
let turn = Promise.resolve();
async function rewrite(file, change) {
  let from;
  try { from = fs.openSync(file, 'r'); } catch (error) { if (error.code === 'ENOENT') return; throw error; }
  const tmp = `${file}.rewrite.tmp`;
  const to = fs.openSync(tmp, 'w', fs.fstatSync(from).mode & 0o777);
  const chunk = Buffer.alloc(1024 * 1024);
  let position = 0, rest = Buffer.alloc(0);
  const write = (data) => {
    const lines = data.toString('utf8').split('\n').map((line) => (line ? change(line) : null)).filter((line) => line !== null);
    if (lines.length) fs.writeSync(to, `${lines.join('\n')}\n`);
  };
  /** Следующий кусок — целыми строками; false — дочитали. */
  const step = () => {
    const n = fs.readSync(from, chunk, 0, chunk.length, position);
    if (!n) return false;
    position += n;
    const data = Buffer.concat([rest, chunk.subarray(0, n)]), end = data.lastIndexOf(0x0a) + 1;
    write(data.subarray(0, end));
    rest = data.subarray(end);
    return true;
  };
  try {
    while (step()) await new Promise((resolve) => { setImmediate(resolve); });
    await new Promise((resolve, reject) => { fs.fsync(to, (error) => (error ? reject(error) : resolve())); });
    while (step());
    if (rest.length) write(rest);
    fs.fsyncSync(to);
    fs.renameSync(tmp, file);
  } finally {
    fs.closeSync(from); fs.closeSync(to);
    fs.rmSync(tmp, { force: true });
  }
}
