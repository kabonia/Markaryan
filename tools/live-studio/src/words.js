// Что человек сказал или написал → что делать сцене. Без самой сцены: проверяется в node (test/words.js).
import { CAT, parse } from './build.js';
export { CAT, parse };

const XRAY = /рентген|трубы|проводк|сети|x.?ray|\bpipes|\bwir(es|ing)|radiograf|tuber[ií]as|cables|透视|水管|电线/;
const BUILD = /постав|постро|добав|посад|build|\bput |\badd |construye|construir|\bpon\b|añade/;
const SEASON = /^(сделай |покажи |пусть |show |make it |muestra )?(зима|зиму|снег|осень|лето|дождь|winter|snow|autumn|fall\b|summer|rain|invierno|nieve|otoño|verano|lluvia|冬|雪|秋|夏|雨)/;
const ROOF_BACK = /(верни|вернуть|надень|закрой|положи|поставь)\S*( назад| обратно| на место)? крыш|крыш\S* (верни|назад|обратно|на место)|^(покажи |весь )?(дом )?с крышей$|roof (back|on)\b|close the roof|(pon|vuelve|cierra|devuelve)\S* (a poner )?(el )?(tejado|techo)|(盖上|放回|恢复|装上)屋顶/;
const ROOF_OFF = /крыш\S* (сним|сня|убер|убра|подн|откр)|(сним|сня|убер|убра|подн|откр)\S* крыш|без крыш|разрез|(lift|remove|without|take off|open)\s+(the )?roof|roof off|no roof|(quita|quitar|levanta|abre|sin)\s+(el )?(tejado|techo)|(掀开|去掉|打开|拿掉)屋顶/;
const FLOORS = [
  /перв\S* этаж|(^|\D)1\S{0,2} этаж$|first floor|ground floor|planta baja|一层|一楼/,
  /втор\S* этаж|(^|\D)2\S{0,2} этаж$|second floor|primera planta|segunda planta|二层|二楼/,
  /трет\S* этаж|(^|\D)3\S{0,2} этаж$|third floor|tercera planta|三层|三楼/,
];
const ENTER = /(?:войти|войди|зайди|зайти|покажи|открой|enter|go into|go to|show|open|entra|muestra|abre|进入|显示|打开)\S*?\s*(?:в |на |the |en la |en el |en |la |el )?([а-яёa-záéíóúñ0-9\- \u4e00-\u9fff]+)$/;
const OTHER = /(гостев|садов|дачн|летн|маленьк|нов|второ)\S* дом|guest ?house|casa de (invitados|huéspedes)/;
const FACADE = /фасад|стен\S* дом|(^|\s)дом(а|у|ом)? из|facade|fachada|外墙/;
const MATS = [['brick', /кирп|brick|ladrillo|砖/], ['stone', /кам|stone|piedra|石/], ['dark', /черн|чёрн|black|negr|黑/], ['slats', /дер|листв|wood|timber|larch|madera|木/], ['plaster', /штук|бел|plaster|white|blanc|涂料|白/]];
const REMOVE = /убер|убра|удал|снес|снос|remove|delete|demolish|quita|elimina|borra|删除|移除|去掉|拆/;
const SHOW = /^(покажи|где|show|where|muestra|dónde|显示|在哪)/;
const ACTS = [['+', /больше|шире|длинн|bigger|wider|longer|más grande|más ancho|更大/], ['-', /меньше|(^|\s)уже|smaller|narrower|más pequeñ|更小/], ['h', /выше|taller|higher|más alto|更高/], ['r', /поверн|rotate|turn|gira|旋转/]];

const stem = x => x.trim().toLowerCase().replace(/ё/g, 'е').slice(0, 4), digits = x => (x.match(/\d+/) || [''])[0];

/** where: { floors – сколько этажей, rooms – [[имя, оно же на языке приложения], …], selected – выбрана постройка, built – что стоит на участке } */
export function understand(text, where) {
  const s = text.trim().toLowerCase();
  if (XRAY.test(s) && !BUILD.test(s)) return { do: 'xray' };
  if (SEASON.test(s) && !/雨棚/.test(s)) return { do: 'season', season: /зим|снег|winter|snow|invierno|nieve|冬|雪/.test(s) ? 'winter' : /осен|autumn|fall|otoño|秋/.test(s) ? 'autumn' : /дожд|rain|lluvia|雨/.test(s) ? 'rain' : 'summer' };
  if (ROOF_BACK.test(s)) return { do: 'view', n: where.floors };
  if (ROOF_OFF.test(s)) return { do: 'view', n: where.floors - 1 };
  const n = FLOORS.findIndex(r => r.test(s)); if (n >= 0 && n < where.floors) return { do: 'view', n };
  if (/(весь|целиком|снаружи)/.test(s) && /дом/.test(s) || /whole house|outside|toda la casa|por fuera|整栋|外面/.test(s)) return { do: 'view', n: where.floors };
  const m = s.match(ENTER);
  if (m) {
    const same = where.rooms.map((r, i) => [i, r]).filter(([, r]) => r.some(x => stem(x) === stem(m[1])));
    if (same.length) return { do: 'room', room: (same.find(([, r]) => digits(r[0]) === digits(m[1])) || same[0])[0] };
  }
  if (FACADE.test(s) && !BUILD.test(s) && !OTHER.test(s)) return { do: 'facade', mat: (MATS.find(q => q[1].test(s)) || [])[0] };
  const o = parse(text);
  if (REMOVE.test(s)) return { do: 'remove', id: o.id };
  const stands = where.built.includes(o.id), act = ACTS.find(a => a[1].test(s));
  if (act && (where.selected || !o.id || stands)) return { do: 'act', act: act[0], id: o.id };
  if (stands && SHOW.test(s)) return { do: 'show', id: o.id };
  return o.id && !o.like ? { do: 'build', o } : { do: 'invent', like: o.id && o };
}

/** подсказки над полем ввода: что написано и что это значит */
export const HINT = [['Беседка 4 на 5', 'беседка 4 на 5'], ['Баня из бревна', 'баня'], ['Бассейн 8 на 4', 'бассейн 8 на 4'], ['Зима', 'зима'], ['Осень', 'осень'], ['Дождь', 'дождь'], ['Лето', 'лето'], ['Фасад из дерева', 'фасад из дерева'], ['Фонтан', 'фонтан'], ['Детская площадка', 'детская площадка'], ['Теплица', 'теплица'], ['Каменный мангал', 'каменный мангал'], ['Снять крышу', 'снять крышу']];
