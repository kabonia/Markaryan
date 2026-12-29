// Ответ ИИ по фото, в котором ничего нет: план без комнат, смета без строк, чек без суммы, комната без размеров, выписка без участка. Человеку с ним
// делать нечего, поэтому это не ответ, а отказ с понятной фразой, и кредиты возвращаются целиком (index.js, paidCallOnce).
// Пустой список дефектов или нулевой счёт — правильные ответы, их здесь нет.
import { ApiError } from './util.js';

const list = (value) => (Array.isArray(value) ? value : []);
const positive = (value) => Number.isFinite(value) && value > 0;
/** Комната, которую приложение построит: контур хотя бы из трёх точек, площадь 0,8–300 м² (Views/RoomCreators.swift). */
function buildable(room) {
  const points = list(room?.polygon).filter((p) => Number.isFinite(p?.[0]) && Number.isFinite(p?.[1]));
  const area = Math.abs(points.reduce((sum, p, i) => { const q = points[(i + 1) % points.length]; return sum + p[0] * q[1] - q[0] * p[1]; }, 0)) / 2;
  return points.length >= 3 && area >= 0.8 && area <= 300;
}

/** Есть ли в ответе то, за чем человек обращался, — по имени инструмента приложения. */
const FOUND = {
  floor_plan: (answer) => list(answer?.rooms).some(buildable),
  quote: (answer) => list(answer?.lines).some((line) => String(line?.name ?? '').trim()),
  receipt: (answer) => positive(answer?.total) && answer.total < 1e12,
  room_size: (answer) => positive(answer?.length) && positive(answer?.width),
  // Выписка на участок: кадастровый номер, площадь или углы границы (в приложении — ParcelExtract).
  land_plot: (answer) => answer?.found !== false && (positive(answer?.area) || list(answer?.points).length >= 3 || /\d+\s*:\s*\d+\s*:\s*\d+\s*:\s*\d+/.test(String(answer?.number ?? '').slice(0, 200))),
  // Постройка по словам: из одной‑двух деталей ничего не соберёшь (в приложении — LiveHouse.checkedBuild).
  yard_model: (answer) => list(answer?.parts).filter((part) => positive(part?.w) && positive(part?.h)).length >= 3,
};
/** Русские фразы — те же, что в приложении: прежние сборки переводят их по своему каталогу. */
const TEXT = {
  floor_plan: {
    ru: 'На картинке не удалось найти комнаты. Снимите план ровнее и крупнее.', en: 'No rooms found in the picture. Shoot the plan straighter and closer.',
    es: 'No se encontraron habitaciones. Fotografía el plano más recto y más de cerca.', zh: '图片中未识别到房间。请拍得更正、更清晰。',
  },
  quote: {
    ru: 'Не нашли строк сметы на фото — снимите ровнее и ближе.', en: 'No quote lines found in the photo — shoot straighter and closer.',
    es: 'No se encontraron líneas del presupuesto en la foto: tómela más recta y más cerca.', zh: '照片中未识别到估价项目——请拍得更正、更近。',
  },
  receipt: {
    ru: 'Не нашли итог на чеке — снимите ровнее, чтобы была видна сумма.', en: "Couldn't find the total on the receipt — shoot straighter so the amount is visible.",
    es: 'No se encontró el total en el ticket: tómelo más recto para que se vea el importe.', zh: '未在小票上找到总额——请拍得更正，确保金额清晰可见。',
  },
  room_size: {
    ru: 'Не получилось оценить размеры комнаты. Снимите её из угла, чтобы были видны пол, потолок и дверь.',
    en: "Couldn't estimate the room size. Shoot it from a corner so that the floor, ceiling and door are visible.",
    es: 'No se pudo estimar el tamaño de la habitación. Fotografíela desde una esquina para que se vean el suelo, el techo y la puerta.',
    zh: '无法估算房间尺寸。请从角落拍摄，让地面、天花板和门都清晰可见。',
  },
  land_plot: {
    ru: 'Не нашли сведений об участке. Снимите лист целиком, ровно и при хорошем свете.',
    en: 'No plot details found. Shoot the whole sheet, straight and in good light.',
    es: 'No se encontraron datos de la parcela. Fotografíe la hoja entera, recta y con buena luz.',
    zh: '未找到地块信息。请在光线充足处端正拍摄整页。',
  },
  yard_model: {
    ru: 'Не получилось собрать. Скажите чуть подробнее, например размер и материал.', en: "Couldn't build it. Say a little more, such as size and material.",
    es: 'No se pudo construir. Da más detalles, como el tamaño y el material.', zh: '没能搭建出来。请说得更具体些，例如尺寸和材料。',
  },
};

/** Ответ как есть; пустой — ошибка 422 с признаком `empty`. `lang` — язык приложения (util.appLanguage; null — русский). */
export function requireContent(name, answer, lang) {
  if (!FOUND[name] || FOUND[name](answer)) return answer;
  const text = TEXT[name];
  throw Object.assign(new ApiError(422, lang ? text[lang] || text.en : text.ru, { code: 'empty' }), { empty: true });
}
