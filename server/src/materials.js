// «Свой материал»: the client sends a photo or a file of a product or a material (tile, facade panel, toilet, sink, wallpaper…).
// The AI says what it is, asks where it goes and how (placement and laying method), and gives English wording for the render.
import * as ai from './ai.js';
import { ApiError, languageNote } from './util.js';

/** Виды 3D‑моделей приложения (как FixtureModel в приложении). */
const KINDS = ['sofa', 'bed', 'table', 'desk', 'chair', 'storage', 'kitchen', 'appliance', 'toilet', 'sink', 'shower', 'bathtub', 'washer', 'mirror', 'towel', 'tv', 'plant', 'light', 'decor', 'none'];
const FINISHES = ['wood-light', 'wood-dark', 'white-gloss', 'fabric', 'velvet', 'leather', 'metal', 'brass', 'marble', 'glass', 'ceramic', 'other'];

const SCHEMA = {
  type: 'object',
  properties: {
    category: { type: 'string', description: 'tile | floor | wall | facade | roof | sanitary | furniture | lighting | door | window | textile | decor | appliance | other' },
    title: { type: 'string', description: 'по-русски, как в магазине: тип, размер, цвет, фактура, бренд/коллекция если видно' },
    english: { type: 'string', description: 'precise English description for an image model: type, colour, pattern, texture, finish, size/format, shape, style' },
    question: { type: 'string', description: 'короткий вопрос клиенту по-русски: куда и как это поставить' },
    placements: { type: 'array', items: { type: 'object', properties: { ru: { type: 'string' }, en: { type: 'string' } } } },
    methods: { type: 'array', items: { type: 'object', properties: { ru: { type: 'string' }, en: { type: 'string' } } } },
    // Для студии комнаты: предмет — сразу 3D‑модель нужного вида и размера; отделка — на стены или пол с размером рисунка.
    kind: { type: 'string', enum: KINDS, description: 'вид 3D‑модели, если это предмет; none — если это отделка или материал' },
    width: { type: 'number', description: 'реальная ширина предмета, м (вдоль стены); 0 — для отделки' },
    depth: { type: 'number', description: 'реальная глубина предмета, м; 0 — для отделки' },
    height: { type: 'number', description: 'реальная высота предмета, м; 0 — для отделки' },
    color: { type: 'string', description: 'основной цвет HEX, например #B08A62' },
    finish: { type: 'string', enum: FINISHES, description: 'основной материал предмета' },
    use: { type: 'string', enum: ['wall', 'floor', 'both', 'none'], description: 'отделка: куда (стены, пол, оба); предмет — none' },
    tileWidthCM: { type: 'number', description: 'отделка: ширина плитки/доски/раппорта обоев, см; предмет — 0' },
    tileHeightCM: { type: 'number', description: 'отделка: высота (длина) плитки/доски/раппорта, см; предмет — 0' },
  },
};

const SYSTEM = `Ты — дизайнер интерьеров и экстерьеров и прораб. Клиент прислал фото или файл товара или материала, который хочет видеть в визуализации.
1. Определи, что это (плитка, керамогранит, мозаика, фасадная панель, кирпич, штукатурка, кровля, ламинат, паркет, обои, краска, унитаз, раковина, ванна, смеситель, душевая, мебель, светильник, дверь, окно, текстиль, декор, техника…), с размером/форматом, цветом, фактурой, отделкой; бренд и коллекцию — только если видны.
2. english — точное описание для модели изображений, чтобы она воспроизвела именно этот предмет.
3. placements — 3–6 вариантов, КУДА это поставить, с учётом типа помещения (например для плитки: пол, стены целиком, фартук, душевая зона, одна акцентная стена; для унитаза: на место существующего, у стены справа…). Первый — самый вероятный.
4. methods — 2–6 вариантов, КАК (для плитки — раскладка: прямая, со смещением 1/2, 1/3, ёлочка, диагональ, вертикально/горизонтально, цвет шва; для фасада — направление панелей; для сантехники — подвесной/напольный монтаж, инсталляция; для обоев — на все стены/акцент). Если способ не нужен — один вариант «как на фото».
5. question — один короткий вопрос клиенту.
6. Если это предмет (мебель, сантехника, техника, светильник, декор): kind — вид 3D‑модели (кресло — chair, тумба/шкаф/стеллаж — storage, раковина с тумбой — sink, люстра/бра — light), width/depth/height — реальные размеры в метрах (как у такого предмета обычно, если точно не видно), color — основной цвет, finish — основной материал; use none, размеры рисунка 0.
7. Если это отделка (плитка, керамогранит, обои, ламинат, паркет, краска, панели, ткань): kind none, размеры предмета 0, use — куда её кладут (wall / floor / both), tileWidthCM и tileHeightCM — размер одной плитки, доски или раппорта обоев в см (краска — 100 × 100), color — основной цвет.
Если на изображении не материал и не предмет интерьера — category other и вопрос, что это и куда.`;

export async function identify(body) {
  const context = [body.screen && `Экран: ${String(body.screen).slice(0, 80)}`, body.room && `Помещение: ${String(body.room).slice(0, 80)}`].filter(Boolean).join('. ');
  const result = await ai.json({
    system: SYSTEM + languageNote(body.language),
    messages: [{ role: 'user', text: `${context || 'Помещение не указано.'}${body.fileName ? `\nФайл: ${String(body.fileName).slice(0, 120)}` : ''}${body.text ? `\nТекст из файла: ${String(body.text).slice(0, 4000)}` : ''}`, image: body.image }],
    schema: SCHEMA, name: 'material', maxTokens: 3000, model: 'anthropic/claude-sonnet-5.5', anyModel: true,
  });
  const options = (list) => (Array.isArray(list) ? list : []).map((o) => ({ ru: String(o?.ru || '').slice(0, 80), en: String(o?.en || '').slice(0, 160) })).filter((o) => o.ru && o.en).slice(0, 6);
  const placements = options(result.placements);
  if (!result.title || !placements.length) throw new ApiError(502, 'ИИ не распознал материал. Попробуйте другое фото.', { retryable: true });
  const num = (value, min, max) => { const n = Number(value); return Number.isFinite(n) ? Math.min(max, Math.max(min, n)) : 0; };
  const kind = KINDS.includes(result.kind) ? result.kind : 'none';
  return {
    category: String(result.category || 'other').slice(0, 20), title: String(result.title).slice(0, 160), english: String(result.english || '').slice(0, 600),
    question: String(result.question || 'Куда это поставить и как?').slice(0, 200), placements, methods: options(result.methods),
    kind,
    size: kind === 'none' ? null : { width: num(result.width, 0.05, 6) || 0.6, depth: num(result.depth, 0.03, 6) || 0.6, height: num(result.height, 0.02, 3) || 0.8 },
    color: /^#[0-9a-f]{6}$/i.test(String(result.color || '')) ? String(result.color).toUpperCase() : null,
    finish: FINISHES.includes(result.finish) ? result.finish : 'other',
    use: ['wall', 'floor', 'both'].includes(result.use) ? result.use : 'none',
    tile: kind === 'none' ? { width: num(result.tileWidthCM, 1, 500) || 30, height: num(result.tileHeightCM, 1, 500) || 30 } : null,
  };
}
