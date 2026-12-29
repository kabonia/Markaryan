// Правила рендера по рецепту: одна инструкция для ИИ на все функции рендера приложения (комната, правка, презентация,
// дом 360°, фотореализм дома, кино‑прогулка, живой 360°, улица 360°, вид из окна, студия, материалы, скан).
// Приложение присылает только рецепт (что за кадр, объектив, свет, что за окном, роли образцов) и факты сцены,
// а текст правил собирается здесь — так правила одинаковы во всех функциях и меняются без новой сборки приложения
// (и позже рецепт можно отправить на видеокарту с ControlNet без правок в приложении).
// Главное правило владельца: рендер не отходит от геометрии и планировки ни на пиксель; ИИ добавляет только реализм
// (материалы, свет), а «обжитость» (книги, пледы, растения) уже построена в 3D — ИИ ничего не дорисовывает.

/** Функции рендера (как RenderFeature в приложении). */
export const FEATURES = ['room', 'room-edit', 'design', 'house360', 'house-photos', 'walk', 'live360', 'street360', 'window-plate', 'ai-shot', 'studio', 'materials', 'scan'];
export const VIEWS = ['interior', 'exterior'];
export const LIGHTS = ['day', 'golden', 'evening'];
export const OUTSIDES = ['sketch', 'plain', 'none'];
export const ROLES = ['lines', 'outside', 'anchor', 'product', 'mask'];
/** Образцов с рецептом — до 8 (без рецепта — до 4, как раньше). */
export const MAX_ROLES = 8;
/** Сколько позиций ролей читается из запроса (с запасом на неизвестные роли, которые потом выпадут вместе с образцом). */
export const MAX_SLOTS = 16;
export const MAX_FACTS = 6_000;

const str = (value, max) => {
  if (typeof value !== 'string') return undefined;
  const text = clean(value).slice(0, max).trim();
  return text || undefined;
};
/** Слово «equirectangular» никогда не попадает в инструкцию по рецепту (модель начинает гнуть прямые). */
const clean = (text) => String(text).replace(/equi-?rectangular/gi, 'perspective').replace(/\s+/g, ' ').trim();

/**
 * Рецепт из запроса → проверенный рецепт или null (нет рецепта, не та версия, неизвестная функция).
 * Плохие значения отбрасываются к значениям по умолчанию, а не дают ошибку: старое приложение не должно ломаться.
 */
export function normalizeRecipe(raw) {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  if (Number(raw.v) !== 1) return null;
  if (!FEATURES.includes(raw.feature)) return null;
  const view = VIEWS.includes(raw.view) ? raw.view : 'interior';
  const fovRaw = typeof raw.fov === 'number' || (typeof raw.fov === 'string' && raw.fov.trim()) ? Number(raw.fov) : NaN;
  const fov = Number.isFinite(fovRaw) ? Math.min(120, Math.max(30, fovRaw)) : 90;
  const attemptRaw = Math.round(Number(raw.attempt));
  const recipe = {
    v: 1,
    feature: raw.feature,
    view,
    fov: Math.round(fov * 10) / 10,
    light: LIGHTS.includes(raw.light) ? raw.light : 'day',
    outside: OUTSIDES.includes(raw.outside) ? raw.outside : (view === 'exterior' ? 'none' : 'sketch'),
    allowDecor: raw.allowDecor === false ? false : true,
    // Роли позиционные: roles[i] — подпись образца i. Неизвестная роль (новое приложение, опечатка) становится null
    // и НЕ сдвигает следующие — иначе, например, «опорное фото» подписалось бы под чужой картинкой.
    roles: positionalRoles(raw.roles),
    attempt: Number.isFinite(attemptRaw) ? Math.min(3, Math.max(1, attemptRaw)) : 1,
  };
  const style = str(raw.style, 400), setting = str(raw.setting, 400), edit = str(raw.edit, 600), fix = str(raw.fix, 600);
  if (style) recipe.style = style;
  if (setting) recipe.setting = setting;
  if (edit) recipe.edit = edit;
  if (fix) recipe.fix = fix;
  return recipe;
}

/** Роли по позициям образцов (до MAX_SLOTS): известная роль — как есть, неизвестная — null на своём месте. */
function positionalRoles(roles) {
  return (Array.isArray(roles) ? roles : []).slice(0, MAX_SLOTS).map((role) => (ROLES.includes(role) ? role : null));
}

/**
 * Роли под фактическое число образцов, по позициям: лишние роли отбрасываются, недостающие — «товар»,
 * неизвестная роль остаётся null на своём месте — такой образец выпадает вместе с ролью (см. /v1/ai/image-edit).
 */
export function alignRoles(roles, count) {
  const list = positionalRoles(roles).slice(0, count);
  while (list.length < count) list.push('product');
  return list;
}

// MARK: Блоки инструкции (экспортируются для проверок)

export const TASK = 'Turn image 1 into a real photograph of the same place, taken from exactly the same camera position, direction and field of view, as a top architectural photographer would shoot it.';
export const TASK_WINDOW = 'Turn image 1 into a real photograph of the view from a window of this apartment, taken from exactly the same camera position, direction and field of view, as a top architectural photographer would shoot it.';
export const GEOMETRY_LOCK = 'Keep every wall, corner, edge, window, door, opening, stair, beam and ceiling line and every object exactly where image 1 has it, with the same perspective, vanishing points, sizes and proportions.'
  + ' Straight lines stay perfectly straight; no fisheye, no barrel or pincushion distortion, no curved walls, no domed ceiling. Do not crop, zoom, extend or reframe.';
export const NO_ADD = 'Do not add, remove, move or resize anything: no new windows, doors, lamps, furniture, pictures, shelves, rugs, plants, curtains or decor.';
export const NO_ADD_EXTERIOR = 'Do not add, remove, move or resize anything: no new windows, doors, buildings, extensions, fences, walls, paths, trees, lamps, furniture or decor.';
export const LIVED_IN = 'Every small object in image 1 (books, cushions, throws, vases, bowls, towels, plants) is real: render each one as a real object in its place.';
export const LIVED_IN_EXTERIOR = 'Every small object in image 1 (planters, garden furniture, outdoor cushions, lanterns) is real: render each one as a real object in its place.';
export const MATERIALS = 'Real materials at true scale: wood grain, fabric weave, matte painted plaster, stone, tile joints; textures follow each surface in perspective. Keep the colours of image 1.';
export const EXTERIOR = 'The house, roof, every window and door, the terrace, fence, paths and trees stay exactly as in image 1. Real facade materials, real roof covering, a real lawn and trees with natural variation. No people, cars, animals or text.';
export const WINDOW_PLATE = 'Every building, street, tree and the horizon stay exactly as in image 1: never add buildings and never change their sizes, heights or positions.'
  + ' Real facade materials, real trees and a natural sky with true atmospheric depth. No people, animals or text.';
export const SCAN = 'Image 1 is a 3D scan of a real place: turn scan noise, holes and smeared textures into the real surfaces they belong to, without changing any shape.';
export const LIGHT = {
  day: 'Soft natural daylight from the windows, balanced exposure like a professional real-estate photo, soft contact shadows; ceiling lights are small recessed downlights.',
  golden: 'Warm low golden-hour sun with long soft shadows, balanced exposure.',
  evening: 'Evening: warm interior lamps on, deep blue dusk outside, balanced exposure.',
};
export const LIGHT_EXTERIOR = {
  day: 'Soft natural daylight under a lightly clouded sky, balanced exposure like a professional architectural photo, soft contact shadows.',
  golden: 'Warm low golden-hour sun with long soft shadows, balanced exposure.',
  evening: 'Evening: warm light glowing from inside the windows, deep blue dusk sky, balanced exposure.',
};
export const ANTI_GLARE = 'No glare, no bright white blobs, no blown-out highlights, no lens flare, no bloom, no haze. Glass is clear and almost invisible; matte surfaces stay matte.';
export const OUTSIDE = {
  sketch: 'Through windows and open doors keep exactly what image 1 shows outside: the same ground, trees, buildings, horizon and sky in the same places and at the same scale; make it photographic but never replace it with another view.',
  plain: 'Through the windows show only soft bright daylight with a gently blurred natural outside; never invent buildings, streets or extra windows.',
  none: 'Keep the plain background around the model as in image 1; add no landscape, garden or street.',
};
export const OUTSIDE_EXTERIOR = {
  sketch: 'Around the house keep exactly what image 1 shows: the same ground, trees, neighbouring buildings, horizon and sky in the same places and at the same scale; make it photographic but never replace it with another view.',
  plain: 'Around the house show only a soft natural background and sky; never invent buildings, streets or extra structures.',
  // Не OUTSIDE.none: «никакого сада» спорило бы с блоком EXTERIOR (живой газон и деревья участка) — модель могла
  // оголить участок. Здесь запрещено только достраивать то, чего нет за участком на картинке 1.
  none: 'Beyond the plot keep the plain background of image 1; do not add neighbouring buildings, streets or landscape that image 1 does not show. The lawn, trees and paths of the plot itself stay and look real.',
};
export const OUTPUT = 'Return one photograph only, with no text, borders or watermarks.';
/**
 * ИИ‑кадр по скану в выбранном образе («Как в игре», «Кино», «Ночь с фонарями», «Зима», «После ремонта» — recipe.style):
 * образ меняет свет, время суток, погоду, сезон и отделку, поэтому вместо задачи фотографа недвижимости, дневного света
 * и запрета на дымку идут эти блоки. Замок геометрии остаётся весь: та же камера, те же линии и проёмы, ничего нового.
 */
export const TASK_LOOK = 'Turn image 1 into a real photograph of the same place in the look described below, taken from exactly the same camera position, direction and field of view.';
export const NO_ADD_LOOK = 'Do not add, remove, move or resize anything: no new windows, doors, walls, buildings, furniture, pictures, shelves, rugs, plants, curtains, fences, trees, vehicles, people or decor, and nothing new on plain walls, floors, ceilings or ground.'
  + ' Light may glow from lamps and windows already in image 1 or fall in from outside the frame; snow, frost or rain may lie on surfaces without changing any shape.';
export const MATERIALS_LOOK = 'Real materials at true scale: wood grain, fabric weave, plaster, stone, tile joints; textures follow each surface in perspective. Every surface keeps its material unless the look asks for new finishes.';
export const EXTERIOR_LOOK = 'The house, roof, every window and door, the terrace, fence, paths and trees stay exactly as in image 1, with real facade and roof materials and a real lawn and trees in the season of the look. No people, cars, animals or text.';
export const LOOK_RULE = 'The look may change the light, time of day, weather, season, finishes and photographic mood; it never changes the camera, the framing or the geometry.';
export const LIGHT_LOOK = 'Light follows the look: natural exposure for its time of day and weather, real shadows cast by the light sources it implies, and every edge of image 1 stays visible.';
export const ANTI_GLARE_LOOK = 'No glare, no bright white blobs, no blown-out highlights, no lens flare. Glass is clear; matte surfaces stay matte.'
  + ' Haze, mist, falling snow or light beams only where the look asks for them, and never thick enough to hide an edge of image 1.';
export const OUTSIDE_LOOK = 'What is seen outside takes the same time of day, weather and season as the look.';
/** Правка рендера («в кружке»): фото остаётся тем же — вместо задачи «сделай фото из эскиза», материалов и света. */
export const EDIT_TASK = 'Edit image 1 in place: it stays the same photograph from the same camera, with the same framing, light, exposure, colours and materials everywhere outside the red circle.';
export const EDIT_LIGHT = 'The changed area takes the light, shadows, perspective and photographic style of the rest of image 1, so the edit is invisible. A new thing has its true real-life size next to its neighbours (a door is about 200 cm high), touches the floor or wall with a thin dark contact line, casts the same soft shadow as they do, and is no sharper, cleaner or brighter than they are.';
/** Правка без текста (приложение не перевело просьбу) — что менять, говорит образец товара или факты сцены. */
export const EDIT_DEFAULT = 'make the change described by the reference images and the scene facts';

const ROLE_SENTENCE = {
  lines: (n) => `Image ${n} is an exact line drawing of image 1: every edge in your photo must lie exactly on these lines.`,
  outside: (n) => `Image ${n} shows the real view outside: what is seen through the windows must match it.`,
  anchor: (n) => `Image ${n} is an approved photo of another view of the same home: use exactly its materials, colours, light and photographic style.`,
  mask: (n) => `Image ${n} is a mask: white marks the only area you may change.`,
};

/** Номера картинок товаров: «Images 4–5» подряд, «Images 4, 6 and 7» вразбивку. */
function productSentence(numbers) {
  if (numbers.length === 1) return `Image ${numbers[0]} shows a real product placed here: match its shape, colour and material.`;
  const consecutive = numbers.every((n, i) => i === 0 || n === numbers[i - 1] + 1);
  const list = consecutive ? `${numbers[0]}–${numbers.at(-1)}` : `${numbers.slice(0, -1).join(', ')} and ${numbers.at(-1)}`;
  return `Images ${list} show the real products placed here: match their shape, colour and material.`;
}

const sentence = (text) => (/[.!?]$/.test(text) ? text : `${text}.`);
const fovText = (fov) => (Number.isInteger(fov) ? String(fov) : fov.toFixed(1));

function rolesBlock(recipe) {
  const lens = `seen through a rectilinear ${fovText(recipe.fov)}° lens`;
  let first;
  // Правка рендера: картинка 1 — уже готовая фотография с красным кругом, а не 3D‑эскиз. Скажи модели «эскиз» —
  // она перерисует всё фото, и проверка «вне круга без изменений» не пройдёт.
  if (recipe.feature === 'room-edit') first = `Image 1 is a finished photograph of a real ${recipe.view === 'exterior' ? 'house and its plot' : 'interior'}, ${lens}; the red circle marks the only area to change.`;
  else if (recipe.feature === 'scan') first = `Image 1 is a 3D scan of a real place (the sketch), ${lens}.`;
  else if (recipe.feature === 'window-plate') first = `Image 1 is an exact 3D render (the sketch) of the view from a window of a real apartment, ${lens}.`;
  else first = `Image 1 is an exact 3D render (the sketch) of a real ${recipe.view === 'exterior' ? 'house and its plot' : 'interior'}, ${lens}.`;
  const parts = [first];
  const products = [];
  recipe.roles.forEach((role, i) => {
    const n = i + 2;
    if (!ROLES.includes(role)) return; // неизвестная роль — без подписи, номера остальных картинок не сдвигаются
    if (role === 'product') {
      if (products.length === 0) parts.push(null); // место первой картинки товара — предложение подставится ниже
      products.push(n);
    } else parts.push(ROLE_SENTENCE[role](n));
  });
  if (products.length) parts[parts.indexOf(null)] = productSentence(products);
  return parts.join(' ');
}

/**
 * Инструкция для модели по рецепту и фактам сцены. Блоки идут по порядку: роли картинок, задача, замок геометрии,
 * ничего не добавлять, обжитость (только из 3D), материалы (или фасад / вид из окна), свет, без бликов, что за окном,
 * правка, исправление после проверки, факты сцены, формат ответа. Правка рендера и скан в выбранном образе — свои наборы.
 */
export function composeRecipePrompt(recipe, facts = '') {
  const r = recipe;
  if (r.feature === 'room-edit') return composeEditPrompt(r, facts);
  if (r.feature === 'scan' && r.style) return composeLookPrompt(r, facts);
  const exterior = r.view === 'exterior';
  const plate = r.feature === 'window-plate';
  const outdoor = exterior || plate;
  const blocks = [rolesBlock(r)];
  blocks.push(plate ? TASK_WINDOW : TASK);
  blocks.push(GEOMETRY_LOCK);
  blocks.push((r.edit ? 'Apart from the requested change: ' : '') + (outdoor ? NO_ADD_EXTERIOR : NO_ADD));
  if (r.allowDecor && !plate) blocks.push(outdoor ? LIVED_IN_EXTERIOR : LIVED_IN);
  if (plate) blocks.push(WINDOW_PLATE);
  else if (exterior) blocks.push(EXTERIOR);
  else blocks.push(MATERIALS);
  if (r.feature === 'scan') blocks.push(SCAN);
  if (r.style) blocks.push(sentence(`Finishes and style (materials and colours only, never the geometry): ${r.style}`));
  blocks.push((outdoor ? LIGHT_EXTERIOR : LIGHT)[r.light] || LIGHT.day);
  blocks.push(ANTI_GLARE);
  if (!plate) blocks.push((exterior ? OUTSIDE_EXTERIOR : OUTSIDE)[r.outside] || OUTSIDE.sketch);
  if (r.setting) blocks.push(sentence(`Setting: ${r.setting}`));
  if (r.edit) {
    blocks.push(`Change only the marked area (inside the red circle, or the white area of the mask): ${r.edit.replace(/[\s.]+$/, '')}.`
      + ' Remove the red circle completely. Everything else stays exactly as in image 1.');
  }
  if (r.fix) blocks.push(`The previous attempt failed an automatic check: ${sentence(r.fix)} Fix this.`);
  const sceneFacts = clean(String(facts ?? '').slice(0, MAX_FACTS));
  if (sceneFacts) blocks.push(`Scene facts: ${sceneFacts}`);
  blocks.push(OUTPUT);
  return blocks.join('\n\n');
}

/**
 * Правка рендера (room-edit): картинка 1 — готовое фото с красным кругом. Без задачи «эскиз → фото», без материалов,
 * стиля, света сцены и «что за окном» — всё это перерисовало бы фото целиком. Остаются: роли, правка на месте,
 * замок геометрии, «ничего сверх просьбы», свет как у остального фото, без бликов, что менять, исправление, факты.
 */
function composeEditPrompt(r, facts) {
  const outdoor = r.view === 'exterior';
  const blocks = [rolesBlock(r), EDIT_TASK, GEOMETRY_LOCK, 'Apart from the requested change: ' + (outdoor ? NO_ADD_EXTERIOR : NO_ADD), EDIT_LIGHT, ANTI_GLARE];
  const edit = (r.edit || EDIT_DEFAULT).replace(/[\s.]+$/, '');
  blocks.push(`Change only the marked area (inside the red circle, or the white area of the mask): ${edit}.`
    + ' Remove the red circle completely. Everything else stays exactly as in image 1.');
  if (r.fix) blocks.push(`The previous attempt failed an automatic check: ${sentence(r.fix)} Fix this.`);
  const sceneFacts = clean(String(facts ?? '').slice(0, MAX_FACTS));
  if (sceneFacts) blocks.push(`Scene facts: ${sceneFacts}`);
  blocks.push(OUTPUT);
  return blocks.join('\n\n');
}

/**
 * Скан в выбранном образе (scan + style): роли, задача «то же место в этом образе», замок геометрии, ничего нового
 * (свет — только из того, что уже есть, или из‑за кадра; снег и иней — поверх поверхностей), обжитость, материалы,
 * скан, образ, свет по образу, без бликов (дымка — только если её просит образ), что за окном в том же образе,
 * место, правка, исправление после проверки, факты сцены, формат ответа. Дневной свет фотографа недвижимости и запрет
 * на дымку здесь не идут — они спорили бы с «Ночью с фонарями», «Зимой» и «Как в игре».
 */
function composeLookPrompt(r, facts) {
  const exterior = r.view === 'exterior';
  const blocks = [rolesBlock(r), TASK_LOOK, GEOMETRY_LOCK, (r.edit ? 'Apart from the requested change: ' : '') + NO_ADD_LOOK];
  if (r.allowDecor) blocks.push(exterior ? LIVED_IN_EXTERIOR : LIVED_IN);
  blocks.push(exterior ? EXTERIOR_LOOK : MATERIALS_LOOK);
  blocks.push(SCAN);
  blocks.push(`Look: ${sentence(r.style)} ${LOOK_RULE}`);
  blocks.push(LIGHT_LOOK);
  blocks.push(ANTI_GLARE_LOOK);
  blocks.push(`${(exterior ? OUTSIDE_EXTERIOR : OUTSIDE)[r.outside] || OUTSIDE.sketch} ${OUTSIDE_LOOK}`);
  if (r.setting) blocks.push(sentence(`Setting: ${r.setting}`));
  if (r.edit) {
    blocks.push(`Change only the marked area (inside the red circle, or the white area of the mask): ${r.edit.replace(/[\s.]+$/, '')}.`
      + ' Remove the red circle completely. Everything else stays exactly as in image 1.');
  }
  if (r.fix) blocks.push(`The previous attempt failed an automatic check: ${sentence(r.fix)} Fix this.`);
  const sceneFacts = clean(String(facts ?? '').slice(0, MAX_FACTS));
  if (sceneFacts) blocks.push(`Scene facts: ${sceneFacts}`);
  blocks.push(OUTPUT);
  return blocks.join('\n\n');
}

/**
 * Самая длинная инструкция по рецепту (все поля рецепта и факты сцены по максимуму, 8 образцов): по ней сервер
 * показывает цену кадра заранее — так кадр никогда не стоит дороже, чем написано в приложении.
 */
export const MAX_PROMPT_CHARS = (() => {
  // Самая длинная подпись образца — у той роли, что повторена 8 раз; товары вразбивку («Images 2, 4, 6 and 8») длиннее,
  // чем подряд; объектив с дробным углом («100.5°») длиннее целого.
  const roleSets = [...ROLES.map((role) => Array(MAX_ROLES).fill(role)),
    Array.from({ length: MAX_ROLES }, (_, i) => (i % 2 ? 'anchor' : 'product'))];
  const long = (n) => 'x'.repeat(n);
  let max = 0;
  for (const feature of FEATURES) {
    for (const view of VIEWS) {
      // «Что за окном» — каждый вариант: у скана улицы в образе самый длинный — «как на эскизе», а не «none» по умолчанию.
      for (const roles of roleSets) {
        for (const outside of OUTSIDES) {
          const recipe = normalizeRecipe({ v: 1, feature, view, roles, outside, fov: 100.5, style: long(400), setting: long(400), edit: long(600), fix: long(600) });
          if (recipe) max = Math.max(max, composeRecipePrompt(recipe, long(MAX_FACTS)).length);
        }
      }
    }
  }
  return max;
})();
