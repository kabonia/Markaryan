// «Сравнить магазины»: цены одних и тех же материалов в разных магазинах города — POST /v1/ai/price-estimate с shops: true.
// Обычный поиск цен ищет «сколько это стоит» и находит у каждой позиции свои магазины: сравнить их между собой нельзя.
// Здесь первый проход ищет по одному и тому же набору сетей (фильтр сайтов у поиска), второй — без фильтра, для позиций,
// где магазинов меньше двух: местные магазины и базы. Поисков не больше, чем заложено в цену задачи (pricing.priceSearchUsd):
// один на позицию за проход. Ответ — та же строка, что у обычного поиска (sources: title, url, price за единицу), и к ней
// магазин, цена на странице, фасовка, «близкий товар» и когда цену нашли (at): из кэша она бывает недельной давности.
import fs from 'node:fs';
import path from 'node:path';
import { ApiError, mapLimit, checkBudget, isOutOfFunds } from './util.js';
import { PRICE_SEARCH_USD } from './pricing.js';
import { normalizePlace } from './market.js';

/** Сети, у которых цена видна на странице без входа. Маркетплейсы сюда не входят: их страницы поиску не открываются. */
export const SHOP_SITES = [
  ['Лемана ПРО', 'lemanapro.ru'], ['Петрович', 'petrovich.ru'], ['ВсеИнструменты.ру', 'vseinstrumenti.ru'], ['Сатурн', 'saturn.net'],
  ['Бауцентр', 'baucenter.ru'], ['Максидом', 'maxidom.ru'], ['Стройландия', 'stroylandiya.ru'], ['Мегастрой', 'megastroy.com'],
  ['Строительный двор', 'sdvor.com'], ['Аксон', 'akson.ru'], ['Порядок.ру', 'poryadok.ru'],
];
const MARKETPLACES = /(^|\.)(ozon\.ru|wildberries\.ru|wb\.ru|market\.yandex\.ru|avito\.ru|megamarket\.ru)$/;
const ENGINES = /(^|\.)(yandex\.(ru|com)|ya\.ru|google\.[a-z.]+|bing\.com|duckduckgo\.com)$/;
/** Позиций в одном запросе: длинный список модель отвечает прозой, а поиск раздувает ответ. */
const BATCH = 4, SECOND_BATCH = 3, OFFERS = 8;

const clean = (v, n) => String(v ?? '').replace(/[\u0000-\u001f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, n);
const num = (v) => {
  const x = typeof v === 'number' ? v : Number(String(v ?? '').replace(/[\s\u00a0\u202f]/g, '').replace(/₽|руб\.?/gi, '').replace(',', '.'));
  return Number.isFinite(x) && x > 0 && x < 1e8 ? x : 0;
};
const round = (x) => Number(x.toPrecision(6));
const median = (list) => { const s = [...list].sort((a, b) => a - b); return s[Math.floor(s.length / 2)]; };

const host = (url) => { try { return new URL(url).hostname.toLowerCase().replace(/^www\./, ''); } catch { return ''; } };
/** Сайт магазина без города в начале: krasnodar.lemanapro.ru → lemanapro.ru. */
export function shopSite(url) {
  const name = host(url);
  if (!name || (ENGINES.test(name) && !MARKETPLACES.test(name))) return '';
  if (MARKETPLACES.test(name)) return name.includes('yandex') ? 'market.yandex.ru' : name.split('.').slice(-2).join('.');
  const parts = name.split('.');
  const tail = /\.(com|msk|spb|org|net)\.ru$/.test(name) ? 3 : 2;
  return parts.slice(-tail).join('.');
}

/** Региональные сети из market-prices/stores.json («Где купить»): владелец добавляет их без обновления приложения. */
function storeSites(city) {
  const file = process.env.MARKET_DIR ? path.join(process.env.MARKET_DIR, 'stores.json') : new URL('../market-prices/stores.json', import.meta.url);
  let list;
  try { list = JSON.parse(fs.readFileSync(file, 'utf8'))?.stores; } catch { return []; }
  const place = normalizePlace(city);
  return (Array.isArray(list) ? list.slice(0, 60) : []).flatMap((s) => {
    const cities = Array.isArray(s?.cities) ? s.cities.map(normalizePlace).filter(Boolean) : [];
    if (s?.disabled === true || (cities.length && !cities.includes(place))) return [];
    const site = shopSite(String(s?.template || '').replace('{q}', 'q'));
    return site && !MARKETPLACES.test(site) ? [[clean(s.title, 40) || site, site]] : [];
  });
}

/** Сайты, где цены у этого списка уже есть (присылает приложение): в них ищем первыми — тогда магазины можно сравнить. */
export function preferredSites(value) {
  return [...new Set((Array.isArray(value) ? value : []).map((v) => clean(v, 80).toLowerCase())
    .filter((v) => /^(?:[a-z0-9-]+\.)+[a-z0-9-]{2,}$/.test(v) && !MARKETPLACES.test(v) && !ENGINES.test(v)))].slice(0, 8);
}

/** Где искать в первом проходе: уже известные магазины, сети города, остальные сети. */
export function sitesFor(city, prefer = []) {
  const known = [...storeSites(city), ...SHOP_SITES];
  const title = (site) => known.find(([, s]) => s === site)?.[0] || site;
  const out = [...prefer.map((site) => [title(site), site]), ...known];
  return out.filter(([, site], i) => out.findIndex(([, s]) => s === site) === i).slice(0, 16);
}

/**
 * Запрос: инструкция и сообщение. `sites` — первый проход: одни и те же магазины для всех позиций; без них — второй:
 * любые магазины города, начиная с тех, где уже нашлись другие позиции (`found`).
 */
export function shopPrompt(city, items, { sites = [], found = [] } = {}) {
  const where = sites.length
    ? `Магазины — одни и те же для всех позиций: ${sites.map(([t, s]) => `${t} (${s})`).join(', ')}. Сеть, которая в городе ${city} не торгует, пропусти.`
    : `Магазины — 3–5 разных, которые продают в городе ${city}: сети, строительные базы, местные магазины, маркетплейсы — последними.${found.length ? ` Сначала посмотри там, где уже нашлись другие позиции: ${found.join(', ')}.` : ''}`;
  const system = `Ты закупщик стройматериалов. Сравни магазины города ${city}: почём одни и те же товары в каждом.
${where}
На каждую позицию — один поиск: товар, фасовка, город ${city} и слово «цена». Всего поисков — не больше ${items.length}.
Товар — ходовая марка и фасовка из запроса, по возможности одна и та же в разных магазинах; другой товар того же назначения — "analog": true.
Цена — только со страницы, где она видна: число в рублях за одну упаковку, штуку или единицу, как на странице. Не видел цену — этот магазин у позиции не пиши. Не выдумывай ссылки и цены; отбрасывай «от 1 ₽», акции «−70%» и прошлые годы.
На позицию — 3–5 предложений, все из разных магазинов; меньше — если больше нигде цены не видно.
Ответ — только JSON: {"items":[{"n","offers":[{"shop","title","url","price","size","analog"}]}]}; n — номер позиции из запроса; shop — название магазина; title — товар с маркой и фасовкой, до 60 знаков; url — прямая ссылка на страницу с этой ценой; price — число; size — число: сколько единиц позиции дают за эту цену (мешок 25 кг для позиции в кг — 25, бухта 100 м для позиции в м — 100, цена за 1 м² — 1). Верни каждую позицию запроса один раз, в том же порядке.`;
  const list = items.map((it, i) => `${i + 1}. [материал] ${it.name}${it.amount ? ` — ${it.amount}` : ''}${it.unit ? ` (ед.: ${it.unit})` : ''}${it.quantity ? `, количество ${it.quantity}` : ''}`).join('\n');
  return { system, content: `Город: ${city}. Цены в магазинах города ${city}.\n${list}` };
}

const UNIT_WORDS = { 'кг': 'кг', 'л': '(?:л|литр[а-я]*)', 'шт': 'шт', 'м': '(?:м|метр[а-я]*)' };
/** Фасовка из названия товара («Волма Слой 30 кг» для позиции в кг → 30); не названа — 0. */
export function sizeInTitle(title, unit) {
  const word = UNIT_WORDS[String(unit || '').toLowerCase().replace(/\.$/, '')];
  if (!word) return 0;
  const found = [...String(title || '').toLowerCase().matchAll(new RegExp(`(\\d+(?:[.,]\\d+)?)\\s*${word}(?![а-яёa-z0-9²])`, 'g'))];
  return found.length ? num(found[found.length - 1][1]) : 0;
}

/**
 * Предложения модели → строка цен. Остаётся только то, чему можно верить: прямая ссылка, цена, магазин не дважды. Забыли
 * фасовку («489 ₽», а в названии «25 кг») — берём её из названия; цена, непохожая на остальные в разы, — ошибка в единице.
 */
export function shopRow(item, offers) {
  const all = (Array.isArray(offers) ? offers : []).map((o) => {
    const url = clean(o?.url, 500), site = shopSite(url), title = clean(o?.title, 100), page = num(o?.price), size = num(o?.size);
    if (!site || !/^https?:\/\/\S+$/.test(url) || !page || size > 1e6) return null;
    // Цена «за 1», а в названии «25 кг»: за упаковку она или за единицу — решают остальные предложения.
    const written = sizeInTitle(title, item.unit), unsure = (size || 1) === 1 && written > 1;
    return { title, url, site, shop: clean(o?.shop, 60) || site, pagePrice: page, size: size || 1, analog: o?.analog === true, written, unsure, told: size > 0 };
  }).filter(Boolean);
  const sure = all.filter((o) => !o.unsure).map((o) => o.pagePrice / o.size);
  const far = (price) => Math.abs(Math.log(price / median(sure)));
  for (const o of all) {
    if (o.unsure) {
      // Сравнить не с чем: мешки и банки продают целиком, а кабель и плинтус — и бухтой, и на метры, как сказала модель.
      const whole = sure.length ? far(o.pagePrice / o.written) < far(o.pagePrice) : !o.told || /^(кг|л)$/i.test(item.unit);
      if (whole) o.size = o.written;
    }
    o.price = round(o.pagePrice / o.size);
  }
  let good = all;
  if (all.length > 2) {
    const usual = median(all.map((o) => o.price));
    good = all.filter((o) => o.price <= usual * 6 && o.price >= usual / 6);
  }
  // Один магазин — одно предложение: тот же товар важнее близкого, потом — дешевле.
  const best = new Map();
  for (const o of good.sort((a, b) => Number(a.analog) - Number(b.analog) || a.price - b.price)) if (!best.has(o.site)) best.set(o.site, o);
  const sources = [...best.values()].sort((a, b) => a.price - b.price).slice(0, OFFERS);
  if (!sources.length) return null;
  const prices = sources.map((o) => o.price);
  return {
    name: item.name, kind: 'material', unit: item.unit, quantity: item.quantity, low: prices[0], typical: median(prices), high: prices[prices.length - 1],
    example: sources[0].title,
    sources: sources.map(({ title, url, price, shop, pagePrice, size, analog }) => ({ title, url, price, shop, pagePrice, size, ...(analog ? { analog: true } : {}) })),
  };
}

/** Свой ключ кэша: у обычного поиска для той же позиции — другие источники, а фасовка здесь важна. */
export const shopKey = (city, item) => `shops:${normalizePlace(city)}|${item.name.toLowerCase()}|${item.unit.toLowerCase()}|${item.amount.toLowerCase()}`;
/** Что придётся искать: без свежей цены в кэше, одинаковые позиции — один раз. */
export const unknownItems = (city, items, cache, fresh) => [...new Map(items.map((it) => [shopKey(city, it), it])).values()].filter((it) => !fresh(cache[shopKey(city, it)]));

/**
 * Найти цены по магазинам. `ask(batch, opts)` — запрос к модели (estimate.askModel), `cache` и `fresh` — общий кэш цен,
 * `save` — записать его. Строка на каждую позицию, в порядке запроса; не нашли — missing, не успели поискать — ещё и failed:
 * такую позицию приложение предложит поискать снова.
 */
export async function shopEstimate({ city, items, prefer = [], cache, fresh, save, ask }) {
  const keyOf = (it) => shopKey(city, it);
  const wanted = unknownItems(city, items, cache, fresh);
  const offers = new Map(), errors = [];
  const run = async (batches, options) => mapLimit(batches, 8, async (batch) => {
    if (errors.some(isOutOfFunds)) return;
    try {
      // Следующий поиск не помещается в оплаченное — дальше не ищем: найденное остаётся.
      checkBudget((PRICE_SEARCH_USD * batch.length) / 5);
      const rows = await ask(batch, { ...options, prompt: shopPrompt(city, batch, options) });
      batch.forEach((it, i) => offers.set(keyOf(it), [...(offers.get(keyOf(it)) || []), ...(Array.isArray(rows[i]?.offers) ? rows[i].offers : [])]));
    } catch (error) { errors.push(error); }
  });
  const split = (list, size) => Array.from({ length: Math.ceil(list.length / size) }, (_, i) => list.slice(i * size, (i + 1) * size));
  const row = (it) => shopRow(it, offers.get(keyOf(it)));

  if (wanted.length) {
    const sites = sitesFor(city, prefer);
    await run(split(wanted, BATCH), { sites });
    // Магазинов меньше двух — сравнивать не с чем: ещё раз, уже без фильтра, начиная с магазинов, где есть другие позиции.
    const thin = wanted.filter((it) => (row(it)?.sources.length || 0) < 2);
    if (thin.length) {
      const seen = new Map();
      for (const it of wanted) for (const s of row(it)?.sources || []) seen.set(s.shop, (seen.get(s.shop) || 0) + 1);
      const found = [...seen].sort((a, b) => b[1] - a[1]).slice(0, 5).map(([shop]) => shop);
      await run(split(thin, SECOND_BATCH), { sites: [], found });
    }
    let priced = 0;
    for (const it of wanted) { const found = row(it); if (found) { cache[keyOf(it)] = { at: Date.now(), row: found }; priced += 1; } }
    if (priced) save();
    const broke = errors.find(isOutOfFunds);
    if (broke) throw broke;
    if (!priced && !items.some((it) => fresh(cache[keyOf(it)]))) {
      // Не нашлось ни одной цены — это ответ, а не сбой связи; `empty` — работы не вышло, кредиты возвращаются целиком.
      const nothing = new ApiError(404, 'Цен на эти позиции в магазинах города не нашлось. Впишите их сами или выберите другой город.', { code: 'no_prices' });
      throw errors.find((e) => e instanceof ApiError) || Object.assign(nothing, { empty: true });
    }
  }
  return items.map((it) => {
    const entry = cache[keyOf(it)];
    if (!entry?.row) return { name: it.name, kind: 'material', unit: it.unit, quantity: it.quantity, missing: true, ...(offers.has(keyOf(it)) ? {} : { failed: true }) };
    return { ...entry.row, quantity: it.quantity || entry.row.quantity, at: new Date(entry.at).toISOString().replace(/\.\d+Z$/, 'Z') };
  });
}
