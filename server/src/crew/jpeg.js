// Проверка присланного снимка: это действительно JPEG, он целый и разумного размера. Возвращает снимок без лишнего —
// без EXIF (там бывает место съёмки), комментариев, миниатюр и всего, что дописано после конца картинки.
// Сами точки не трогаем: разбираем только заголовки, поэтому это быстро и без сторонних библиотек.

/** Кадр картинки (SOF): высота и ширина. C4, C8 и CC — не кадры, а таблицы. */
const isFrame = (m) => m >= 0xc0 && m <= 0xcf && m !== 0xc4 && m !== 0xc8 && m !== 0xcc;

/** Что из служебных блоков нужно для верного цвета: короткий JFIF, метка Adobe и цветовой профиль. */
function keeps(marker, body) {
  if (marker === 0xe0) return body.length <= 64;
  if (marker === 0xee) return body.length <= 64;
  if (marker === 0xe2) return body.subarray(0, 12).toString('latin1') === 'ICC_PROFILE\0';
  if (marker >= 0xe0 && marker <= 0xef) return false;
  return marker !== 0xfe;
}

/** { data, width, height } или null, если это не целый JPEG со сторонами от `minSide` до `maxSide` точек. */
export function cleanJpeg(buffer, { minSide = 16, maxSide = 4096, maxPixels = 13_000_000 } = {}) {
  if (!Buffer.isBuffer(buffer) || buffer.length < 100 || buffer[0] !== 0xff || buffer[1] !== 0xd8) return null;
  const parts = [buffer.subarray(0, 2)];
  let at = 2, width = 0, height = 0, scans = 0;
  while (at + 1 < buffer.length) {
    if (buffer[at] !== 0xff) return null;
    // Перед меткой может стоять сколько угодно заполнителей FF.
    while (buffer[at + 1] === 0xff) at += 1;
    const marker = buffer[at + 1];
    if (marker === undefined || marker === 0x00) return null;
    if (marker === 0xd9) {
      if (!scans || !width || !height) return null;
      parts.push(buffer.subarray(at, at + 2));
      return { data: Buffer.concat(parts), width, height };
    }
    if (at + 4 > buffer.length || (marker >= 0xd0 && marker <= 0xd8) || marker === 0x01) return null;
    const length = buffer.readUInt16BE(at + 2);
    let end = at + 2 + length;
    if (length < 2 || end > buffer.length) return null;
    const body = buffer.subarray(at + 4, end);
    if (isFrame(marker)) {
      if (body.length < 6 || width) return null;
      height = body.readUInt16BE(1);
      width = body.readUInt16BE(3);
      if (Math.min(width, height) < minSide || Math.max(width, height) > maxSide || width * height > maxPixels) return null;
    }
    if (marker === 0xda) {
      if (!width) return null;
      // Сжатые точки: до следующей метки (FF00 и FFD0…FFD7 — внутри данных).
      for (;;) {
        end = buffer.indexOf(0xff, end);
        if (end < 0 || end + 1 >= buffer.length) return null;
        const next = buffer[end + 1];
        if (next === 0x00 || (next >= 0xd0 && next <= 0xd7)) end += 2;
        else if (next === 0xff) end += 1;
        else break;
      }
      scans += 1;
      parts.push(buffer.subarray(at, end));
    } else if (keeps(marker, body)) {
      parts.push(buffer.subarray(at, end));
    }
    at = end;
  }
  return null;
}
