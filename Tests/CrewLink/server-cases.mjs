// Договор между приложением и сервером (Tests/CrewLink): тело ссылки пишет код приложения, а принимает и отвечает на него
// настоящий код сервера (server/src/crew.js). «Мастер» открывает страницу, присылает фото с сообщением, сдаёт работу и
// задачу, исправляет замечание. Ответы сервера приложение читает следующим шагом теста. Данные — выдуманные.
// Запуск: NODE_ENV=test DATA_DIR=<временная папка> node Tests/CrewLink/server-cases.mjs <тело.json> <ответы.json>
import fs from 'node:fs';
import crypto from 'node:crypto';
const crew = await import('../../server/src/crew.js');
const body = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const INSTALL = 'INSTALL-CREW-TEST-0001';

/** JPEG, целый по строению: размеры есть, точки — шум. */
function jpeg(w = 1600, h = 1200) {
  const segment = (marker, data) => { const head = Buffer.from([0xff, marker, 0, 0]); head.writeUInt16BE(data.length + 2, 2); return Buffer.concat([head, data]); };
  return Buffer.concat([Buffer.from([0xff, 0xd8]), segment(0xdb, Buffer.alloc(65, 1)), segment(0xc0, Buffer.from([8, h >> 8, h & 255, w >> 8, w & 255, 1, 1, 0x11, 0])),
    segment(0xda, Buffer.from([1, 1, 0, 0, 63, 0])), Buffer.alloc(3000, 0x5a), Buffer.from([0xff, 0xd9])]);
}
async function web(at, data) {
  let out = null;
  const raw = Buffer.isBuffer(data) ? data : Buffer.from(JSON.stringify(data));
  const res = { writeHead(status) { if (status !== 200) throw new Error(`${at}: ${status}`); }, end(chunk) { out = Buffer.from(chunk); } };
  await crew.route({ method: 'POST', headers: { 'content-length': String(raw.length) } }, res, new URL(at, 'http://local'), { ip: '10.0.0.1', readBody: async () => JSON.parse(raw.toString()), readRaw: async () => raw });
  return JSON.parse(out.toString());
}

const made = crew.create(INSTALL, body);
const id = made.link.id;
for (const name of made.need) crew.addPicture(INSTALL, id, name, jpeg());
const page = (await web(`/b/${id}/hello`, {})).state;
const photos = Array.from({ length: 4 }, () => crypto.randomUUID());
for (const photo of photos) await web(`/b/${id}/p/${photo}`, jpeg());
const send = (more) => web(`/b/${id}/send`, { id: crypto.randomUUID(), ...more });
await send({ kind: 'report', text: 'Затёр швы\nПоставил порог', needs: 'Затирка 1 кг', photos: photos.slice(0, 2) });
await send({ kind: 'done', job: body.jobs.find((j) => j.kind === 'work').id, photos: photos.slice(2, 3), text: '' });
await send({ kind: 'done', job: body.jobs.find((j) => j.kind === 'task').id, photos: [], text: 'Два слоя' });
await send({ kind: 'fixed', fix: body.fixes[0].id, photos: photos.slice(3), text: 'Затёр заново' });
const replies = crew.sync(INSTALL, { links: [{ id, after: 0 }] });
// Обрыв: приложение не подтвердило — сервер отдаёт то же самое ещё раз.
const again = crew.sync(INSTALL, { links: [{ id, after: 0 }] });
// Записало слова, а фото скачало только до первого ответа.
const words = crew.sync(INSTALL, { links: [{ id, after: 4, got: 1 }] });
const later = crew.sync(INSTALL, { links: [{ id, after: 4, got: 4 }, { id: 'AAAAAAAAAAAAAAAAAAAAAA', after: 0 }] });
const others = crew.sync(INSTALL, { links: [] });
fs.writeFileSync(process.argv[3], JSON.stringify({ made, repeated: crew.create(INSTALL, body), page, photos, replies, again, words, later, others }));
crew.close(INSTALL, id, 4);
