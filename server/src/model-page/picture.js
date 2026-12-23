// Снимок страницы (JPEG): настоящий ли и какого размера — мессенджеру нужны ширина и высота, чтобы сразу показать картинку.

/** { width, height } по заголовку кадра JPEG; не JPEG — null. */
export function jpegSize(data) {
  if (!Buffer.isBuffer(data) || data.length < 100 || data[0] !== 0xff || data[1] !== 0xd8) return null;
  let at = 2;
  while (at + 9 < data.length) {
    if (data[at] !== 0xff) return null;
    const marker = data[at + 1];
    if (marker === 0xff) { at += 1; continue; }
    if (marker === 0x01 || (marker >= 0xd0 && marker <= 0xd8)) { at += 2; continue; }
    if (marker === 0xd9 || marker === 0xda) return null;
    if (marker >= 0xc0 && marker <= 0xcf && ![0xc4, 0xc8, 0xcc].includes(marker)) {
      const height = data.readUInt16BE(at + 5), width = data.readUInt16BE(at + 7);
      return width && height ? { width, height } : null;
    }
    at += 2 + data.readUInt16BE(at + 2);
  }
  return null;
}
