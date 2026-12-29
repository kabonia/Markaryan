// «Найти такую же»: похожие вещи в магазинах — с ценой и размером. POST /v1/ai/price-estimate с similar: true и одной позицией
// (что за вещь — name, её размеры — amount). Обычный поиск цен отвечает «сколько это стоит» и размеров не знает; здесь важны
// карточки товаров. Ответ — та же строка, что у обычного поиска (sources: title, url, price), к ней магазин и размеры в
// сантиметрах — если они написаны на странице. Прежнее приложение этого признака не шлёт, прежний сервер его не замечает.
import { ApiError, checkBudget } from './util.js';
import { PRICE_SEARCH_USD } from './pricing.js';
import { normalizePlace } from './market.js';
import { shopSite } from './shop-prices.js';

const MOST = 8;
const clean = (v, n) => String(v ?? '').replace(/[\u0000-\u001f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, n);
const num = (v) => {
  const x = typeof v === 'number' ? v : Number(String(v ?? '').replace(/[\s\u00a0\u202f]/g, '').replace(/₽|руб\.?|см/gi, '').replace(',', '.'));
  return Number.isFinite(x) && x > 0 && x < 1e8 ? x : 0;
};
/** Размер вещи, см: меньше сантиметра и больше восьми метров — ошибка чтения. */
const size = (v) => { const x = num(v); return x >= 1 && x <= 800 ? Math.round(x * 10) / 10 : 0; };

export function similarPrompt(city, item) {
  const system = `Ты подбираешь мебель и вещи для дома. Найди в интернет‑магазинах с доставкой в город ${city} похожие товары.
Похожий — тот же вид вещи, близкая форма, цвет и материал; размеры — ближе к названным. Не меньше трёх разных магазинов.
Только карточки товаров, которые ты нашёл: прямая ссылка на товар, цена в рублях со страницы. Не видел цену или ссылку — не пиши этот товар.
Размеры — в сантиметрах, как на странице; не написаны — 0. Ничего не придумывай.
Ответ — только JSON: {"items":[{"n":1,"offers":[{"shop","title","url","price","width","depth","height"}]}]}; 5–8 товаров, самые похожие первыми.`;
  return { system, content: `Город: ${city}. Купить с доставкой: ${item.name}${item.amount ? `, размер ${item.amount}` : ''}. Цена и размеры.` };
}

/** Ответ модели → товары, которым можно верить: прямая ссылка, цена, один товар — один раз. nil — ни одного. */
export function similarRow(item, offers) {
  const seen = new Set();
  const sources = (Array.isArray(offers) ? offers : []).map((o) => {
    const url = clean(o?.url, 500), site = shopSite(url), title = clean(o?.title, 120), price = num(o?.price);
    if (!site || !/^https?:\/\/\S+$/.test(url) || !title || price < 50 || seen.has(url)) return null;
    seen.add(url);
    const width = size(o?.width), depth = size(o?.depth), height = size(o?.height);
    return { title, url, price, shop: clean(o?.shop, 60) || site, ...(width ? { width } : {}), ...(depth ? { depth } : {}), ...(height ? { height } : {}) };
  }).filter(Boolean).slice(0, MOST);
  if (!sources.length) return null;
  const prices = sources.map((s) => s.price).sort((a, b) => a - b);
  return { name: item.name, kind: 'material', unit: 'шт', quantity: 1, low: prices[0], typical: prices[Math.floor(prices.length / 2)], high: prices[prices.length - 1],
    example: sources[0].title, sources };
}

export const similarKey = (city, item) => `similar:${normalizePlace(city)}|${item.name.toLowerCase()}|${(item.amount || '').toLowerCase()}`;

/** Одна вещь — один поиск; пусто — второй, без размеров: редкий размер иначе прячет все похожие вещи. again — «Поискать ещё раз»:
 *  ищем заново, найденное раньше не отдаём. */
export async function similarGoods({ city, item, again = false, cache, fresh, save, ask }) {
  const key = similarKey(city, item);
  if (again || !fresh(cache[key])) {
    let row = null, failure = null;
    for (const [turn, wanted] of (item.amount ? [item, { ...item, amount: '' }] : [item]).entries()) {
      // Второй поиск — только если он помещается в оплаченное.
      if (turn) { try { checkBudget(PRICE_SEARCH_USD); } catch { break; } }
      try {
        row = similarRow(item, (await ask([wanted], { prompt: similarPrompt(city, wanted) }))[0]?.offers);
      } catch (error) { failure = error; break; }
      if (row) break;
    }
    if (!row) {
      const nothing = new ApiError(404, 'Похожих вещей с ценой не нашлось. Попробуйте снять предмет с другой стороны.', { code: 'no_prices' });
      // Ничего не нашли — работы не вышло, кредиты возвращаются целиком.
      throw failure instanceof ApiError ? failure : Object.assign(nothing, { empty: true });
    }
    cache[key] = { at: Date.now(), row };
    save();
  }
  return [cache[key].row];
}
