// Minimal .xlsx reader without dependencies: the zip directory, shared strings and every sheet as tab-separated text.
// Enough for estimates and bills of quantities (values, not formatting). Old binary .xls is not supported.
import zlib from 'node:zlib';
import { ApiError } from './util.js';

// Пределы против «бомб»: один лист после распаковки — не больше 24 МБ, вся книга — не больше 64 МБ, колонок — как в Excel.
const MAX_PART = 24 * 1024 * 1024;
const MAX_TOTAL = 64 * 1024 * 1024;
const MAX_COLUMN = 16_383; // XFD

const damaged = () => new ApiError(400, 'Файл Excel повреждён или это не .xlsx.');
function unzip(buffer) {
  let inflated = 0;
  let end = buffer.length - 22;
  while (end >= 0 && buffer.readUInt32LE(end) !== 0x06054b50) end -= 1;
  if (end < 0) throw damaged();
  const count = buffer.readUInt16LE(end + 10);
  let p = buffer.readUInt32LE(end + 16);
  const files = new Map();
  for (let i = 0; i < count; i += 1) {
    // Из файла пропал кусок или оглавление большого формата (ZIP64): адреса ведут мимо.
    if (p + 46 > buffer.length || buffer.readUInt32LE(p) !== 0x02014b50) throw damaged();
    const method = buffer.readUInt16LE(p + 10);
    const size = buffer.readUInt32LE(p + 20);
    const nameLength = buffer.readUInt16LE(p + 28);
    const extra = buffer.readUInt16LE(p + 30);
    const comment = buffer.readUInt16LE(p + 32);
    const local = buffer.readUInt32LE(p + 42);
    const name = buffer.toString('utf8', p + 46, p + 46 + nameLength);
    if (local + 30 > buffer.length) throw damaged();
    const start = local + 30 + buffer.readUInt16LE(local + 26) + buffer.readUInt16LE(local + 28);
    const raw = buffer.subarray(start, start + size);
    let cached;
    files.set(name, () => {
      if (cached !== undefined) return cached;
      let data;
      try {
        data = method === 8 ? zlib.inflateRawSync(raw, { maxOutputLength: MAX_PART }) : raw;
      } catch (error) {
        if (error?.code === 'ERR_BUFFER_TOO_LARGE' || error instanceof RangeError) throw new ApiError(413, 'Файл Excel слишком большой: разделите его на несколько.');
        throw damaged();
      }
      if (data.length > MAX_PART) throw new ApiError(413, 'Файл Excel слишком большой: разделите его на несколько.');
      inflated += data.length;
      if (inflated > MAX_TOTAL) throw new ApiError(413, 'Файл Excel слишком большой: разделите его на несколько.');
      cached = plain(data.toString('utf8'));
      return cached;
    });
    p += 46 + nameLength + extra + comment;
  }
  return files;
}

/** Программы на .NET пишут `<x:row>` вместо `<row>`: приставку корневого тега убираем у всех. */
function plain(xml) {
  const prefix = /^(?:[^<]|<[?!][^>]*>)*<([\w-]+:)/.exec(xml.slice(0, 2_000))?.[1];
  return prefix ? xml.replaceAll(`<${prefix}`, '<').replaceAll(`</${prefix}`, '</') : xml;
}

const sign = (code) => { try { return String.fromCodePoint(code); } catch { return ''; } };
const decode = (s) => s.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&#(\d+);/g, (_, n) => sign(Number(n)))
  .replace(/&#x([0-9a-f]+);/gi, (_, n) => sign(Number.parseInt(n, 16))).replace(/&amp;/g, '&');
const texts = (xml) => [...xml.matchAll(/<t[^>]*>([\s\S]*?)<\/t>/g)].map((m) => decode(m[1])).join('');
/** Атрибуты тега: программы пишут их в любом порядке. */
const attributes = (tag) => Object.fromEntries([...tag.matchAll(/([\w:]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/g)].map((m) => [m[1], decode(m[2] ?? m[3])]));
const column = (ref) => [...ref.replace(/\d+/g, '')].reduce((n, ch) => n * 26 + ch.charCodeAt(0) - 64, 0) - 1;

/** All sheets of the workbook as text: «## Лист» and rows with cells separated by tabs. */
export function xlsxToText(base64, maxChars = 120_000) {
  const files = unzip(Buffer.from(base64, 'base64'));
  const shared = files.has('xl/sharedStrings.xml') ? [...files.get('xl/sharedStrings.xml')().matchAll(/<si\b[^>]*?(?:\/>|>([\s\S]*?)<\/si>)/g)].map((m) => texts(m[1] ?? '')) : [];
  const workbook = files.has('xl/workbook.xml') ? files.get('xl/workbook.xml')() : '';
  const rels = files.has('xl/_rels/workbook.xml.rels') ? files.get('xl/_rels/workbook.xml.rels')() : '';
  const targets = new Map([...rels.matchAll(/<Relationship\b[^>]*>/g)].map((m) => attributes(m[0])).map((a) => [a.Id, String(a.Target ?? '').replace(/^\/?(xl\/)?/, 'xl/')]));
  let sheets = [...workbook.matchAll(/<sheet\b[^>]*>/g)].map((m) => attributes(m[0])).map((a) => ({ name: a.name ?? '', path: targets.get(a['r:id']) }));
  if (!sheets.some((sheet) => files.has(sheet.path))) sheets = [...files.keys()].filter((k) => /^xl\/worksheets\/sheet\d+\.xml$/.test(k)).map((path, i) => ({ name: `Лист ${i + 1}`, path }));
  const out = [];
  let size = 0;
  for (const sheet of sheets) {
    if (size >= maxChars) break;
    if (!files.has(sheet.path)) continue;
    out.push(`## ${sheet.name}`);
    for (const row of files.get(sheet.path)().matchAll(/<row[^>]*>([\s\S]*?)<\/row>/g)) {
      const cells = [];
      for (const c of row[1].matchAll(/<c([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
        const attrs = c[1]; const body = c[2] || '';
        const ref = (attrs.match(/r="([A-Z]+\d+)"/) || [])[1];
        const type = (attrs.match(/t="([^"]+)"/) || [])[1];
        const v = (body.match(/<v>([\s\S]*?)<\/v>/) || [])[1];
        let value = '';
        if (type === 's' && v !== undefined) value = shared[Number(v)] ?? '';
        else if (type === 'inlineStr') value = texts(body);
        else if (v !== undefined) value = decode(v);
        const index = ref ? column(ref) : cells.length;
        // Колонка дальше XFD — испорченный или подложный файл: такую ячейку пропускаем (иначе массив на сотни миллионов).
        if (!(index >= 0 && index <= MAX_COLUMN)) continue;
        cells[index] = value.replace(/\s+/g, ' ').trim();
      }
      const line = Array.from(cells, (x) => x ?? '').join('\t').replace(/\t+$/, '');
      if (!line.trim()) continue;
      out.push(line);
      size += line.length + 1;
      if (size >= maxChars) break;
    }
  }
  const text = out.join('\n').slice(0, maxChars);
  if (!text.replace(/##.*$/gm, '').trim()) throw new ApiError(400, 'В файле Excel не нашлось данных.');
  return text;
}
