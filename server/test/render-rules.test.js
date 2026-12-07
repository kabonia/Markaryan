// Правила рендера по рецепту: проверка рецепта, порядок и состав блоков инструкции, номера картинок образцов.
import test from 'node:test';
import assert from 'node:assert/strict';
import {
  normalizeRecipe, composeRecipePrompt, alignRoles,
  TASK, TASK_WINDOW, GEOMETRY_LOCK, NO_ADD, NO_ADD_EXTERIOR, LIVED_IN, LIVED_IN_EXTERIOR, MATERIALS, EXTERIOR, WINDOW_PLATE, SCAN,
  LIGHT, LIGHT_EXTERIOR, ANTI_GLARE, OUTSIDE, OUTSIDE_EXTERIOR, OUTPUT, MAX_FACTS,
  EDIT_TASK, EDIT_LIGHT, EDIT_DEFAULT, MAX_PROMPT_CHARS, FEATURES, VIEWS,
  TASK_LOOK, NO_ADD_LOOK, MATERIALS_LOOK, EXTERIOR_LOOK, LOOK_RULE, LIGHT_LOOK, ANTI_GLARE_LOOK, OUTSIDE_LOOK,
} from '../src/render-rules.js';

const recipe = (extra = {}) => normalizeRecipe({ v: 1, feature: 'room', view: 'interior', ...extra });

test('normalizeRecipe: no recipe, wrong version or unknown feature → null', () => {
  assert.equal(normalizeRecipe(undefined), null);
  assert.equal(normalizeRecipe(null), null);
  assert.equal(normalizeRecipe('room'), null);
  assert.equal(normalizeRecipe([1]), null);
  assert.equal(normalizeRecipe({ feature: 'room' }), null);
  assert.equal(normalizeRecipe({ v: 2, feature: 'room' }), null);
  assert.equal(normalizeRecipe({ v: 1, feature: 'panorama' }), null);
  assert.equal(normalizeRecipe({ v: 1 }), null);
  for (const feature of ['room', 'room-edit', 'design', 'house360', 'house-photos', 'walk', 'live360', 'street360', 'window-plate', 'ai-shot', 'studio', 'materials', 'scan']) {
    assert.equal(normalizeRecipe({ v: 1, feature }).feature, feature);
  }
});

test('normalizeRecipe: defaults and bad values dropped', () => {
  const r = normalizeRecipe({ v: 1, feature: 'live360' });
  assert.deepEqual(r, { v: 1, feature: 'live360', view: 'interior', fov: 90, light: 'day', outside: 'sketch', allowDecor: true, roles: [], attempt: 1 });
  // Снаружи по умолчанию — без пейзажа вокруг модели.
  assert.equal(normalizeRecipe({ v: 1, feature: 'house360', view: 'exterior' }).outside, 'none');
  const bad = normalizeRecipe({
    v: 1, feature: 'walk', view: 'sideways', fov: 500, light: 'disco', outside: 'mars', allowDecor: 'no',
    roles: ['lines', 'video', 'anchor', 7, 'product', 'mask', 'outside', 'product', 'product', 'product', 'product'], attempt: 9,
    style: 's'.repeat(1000), setting: '  pine plot  ', edit: 'e'.repeat(2000), fix: 42,
  });
  assert.equal(bad.view, 'interior');
  assert.equal(bad.fov, 120);
  assert.equal(bad.light, 'day');
  assert.equal(bad.outside, 'sketch');
  assert.equal(bad.allowDecor, true, 'only an explicit false turns the lived-in rule off');
  // Роли позиционные: неизвестные остаются null на своём месте и не сдвигают следующие.
  assert.deepEqual(bad.roles, ['lines', null, 'anchor', null, 'product', 'mask', 'outside', 'product', 'product', 'product', 'product']);
  assert.equal(normalizeRecipe({ v: 1, feature: 'room', roles: Array(40).fill('product') }).roles.length, 16);
  assert.equal(bad.attempt, 3);
  assert.equal(bad.style.length, 400);
  assert.equal(bad.setting, 'pine plot');
  assert.equal(bad.edit.length, 600);
  assert.equal(bad.fix, undefined);
  assert.equal(normalizeRecipe({ v: 1, feature: 'room', fov: 10 }).fov, 30);
  assert.equal(normalizeRecipe({ v: 1, feature: 'room', fov: 'wide' }).fov, 90);
  assert.equal(normalizeRecipe({ v: 1, feature: 'room', fov: null }).fov, 90);
  assert.equal(normalizeRecipe({ v: 1, feature: 'room', fov: 100 }).fov, 100);
  assert.equal(normalizeRecipe({ v: 1, feature: 'room', attempt: 0 }).attempt, 1);
  assert.equal(normalizeRecipe({ v: 1, feature: 'room', attempt: 2 }).attempt, 2);
  assert.equal(normalizeRecipe({ v: 1, feature: 'room', allowDecor: false }).allowDecor, false);
  assert.equal(normalizeRecipe({ v: 1, feature: 'room', style: '   ' }).style, undefined);
});

test('alignRoles: extra roles dropped, missing ones become products', () => {
  assert.deepEqual(alignRoles(['lines', 'anchor', 'product'], 2), ['lines', 'anchor']);
  assert.deepEqual(alignRoles(['lines'], 3), ['lines', 'product', 'product']);
  assert.deepEqual(alignRoles(undefined, 1), ['product']);
  // Неизвестная роль не сдвигает следующие: «опорное фото» остаётся под своей картинкой.
  assert.deepEqual(alignRoles(['lines', 'depth', 'anchor'], 3), ['lines', null, 'anchor']);
  assert.deepEqual(alignRoles(['lines', null, 'anchor'], 4), ['lines', null, 'anchor', 'product']);
});

test('composeRecipePrompt: every block in order, geometry lock and anti-glare always', () => {
  const p = composeRecipePrompt(recipe(), 'Living room 5.2 x 4.1 m, ceiling 2.7 m.');
  const order = [
    'Image 1 is an exact 3D render (the sketch) of a real interior, seen through a rectilinear 90° lens.',
    TASK, GEOMETRY_LOCK, NO_ADD, LIVED_IN, MATERIALS, LIGHT.day, ANTI_GLARE, OUTSIDE.sketch,
    'Scene facts: Living room 5.2 x 4.1 m, ceiling 2.7 m.', OUTPUT,
  ];
  let at = -1;
  for (const block of order) {
    const i = p.indexOf(block);
    assert.ok(i > at, `block out of order or missing: ${block.slice(0, 50)}`);
    at = i;
  }
  for (const extra of [{ view: 'exterior' }, { feature: 'window-plate', view: 'exterior' }, { feature: 'scan' }, { allowDecor: false }, { light: 'evening' }, { outside: 'none' }]) {
    const text = composeRecipePrompt(recipe(extra), '');
    assert.ok(text.includes(GEOMETRY_LOCK), JSON.stringify(extra));
    assert.ok(text.includes(ANTI_GLARE), JSON.stringify(extra));
    assert.ok(text.endsWith(OUTPUT));
  }
  assert.match(GEOMETRY_LOCK, /no fisheye/);
  assert.match(GEOMETRY_LOCK, /no domed ceiling/);
  assert.match(composeRecipePrompt(recipe({ fov: 100 }), ''), /rectilinear 100° lens/);
  assert.match(composeRecipePrompt(recipe({ fov: 74.25 }), ''), /rectilinear 74\.3° lens/);
});

test('composeRecipePrompt: lived-in only with allowDecor', () => {
  assert.ok(composeRecipePrompt(recipe(), '').includes(LIVED_IN));
  assert.ok(!composeRecipePrompt(recipe({ allowDecor: false }), '').includes(LIVED_IN));
  assert.ok(composeRecipePrompt(recipe({ view: 'exterior' }), '').includes(LIVED_IN_EXTERIOR));
  assert.ok(!composeRecipePrompt(recipe({ view: 'exterior', allowDecor: false }), '').includes(LIVED_IN_EXTERIOR));
  // ИИ ничего не добавляет: обжитость — только из 3D.
  assert.ok(composeRecipePrompt(recipe(), '').includes(NO_ADD));
});

test('composeRecipePrompt: light and outside variants', () => {
  for (const light of ['day', 'golden', 'evening']) {
    assert.ok(composeRecipePrompt(recipe({ light }), '').includes(LIGHT[light]));
    assert.ok(composeRecipePrompt(recipe({ light, view: 'exterior' }), '').includes(LIGHT_EXTERIOR[light]));
  }
  for (const outside of ['sketch', 'plain', 'none']) {
    const text = composeRecipePrompt(recipe({ outside }), '');
    assert.ok(text.includes(OUTSIDE[outside]), outside);
    for (const other of ['sketch', 'plain', 'none'].filter((o) => o !== outside)) assert.ok(!text.includes(OUTSIDE[other]), `${outside} has ${other}`);
    assert.ok(composeRecipePrompt(recipe({ outside, view: 'exterior' }), '').includes(OUTSIDE_EXTERIOR[outside]));
  }
  assert.match(OUTSIDE.sketch, /never replace it with another view/);
  assert.match(OUTSIDE.plain, /never invent buildings/);
});

test('composeRecipePrompt: exterior, window plate and scan variants', () => {
  const ext = composeRecipePrompt(recipe({ feature: 'house360', view: 'exterior' }), '');
  assert.match(ext, /of a real house and its plot, seen through a rectilinear 90° lens/);
  assert.ok(ext.includes(EXTERIOR));
  assert.ok(ext.includes(NO_ADD_EXTERIOR));
  assert.ok(!ext.includes(MATERIALS) && !ext.includes(LIVED_IN) && !ext.includes(LIGHT.day));
  assert.ok(!ext.includes('recessed downlights'));

  const plate = composeRecipePrompt(recipe({ feature: 'window-plate', view: 'exterior', outside: 'sketch' }), '');
  assert.ok(plate.includes(TASK_WINDOW));
  assert.match(plate, /a real photograph of the view from a window of this apartment/);
  assert.ok(plate.includes(WINDOW_PLATE));
  assert.match(plate, /never add buildings and never change their sizes/);
  assert.ok(!plate.includes(EXTERIOR) && !plate.includes(LIVED_IN_EXTERIOR) && !plate.includes(OUTSIDE.sketch));

  const scan = composeRecipePrompt(recipe({ feature: 'scan' }), '');
  assert.match(scan, /^Image 1 is a 3D scan of a real place/);
  assert.ok(scan.includes(SCAN));
});

test('composeRecipePrompt: scan in a chosen look (winter, night with lamps, game) — the look leads, geometry stays locked', () => {
  const winter = 'Show this same scene in winter with fresh snow and soft overcast light, photorealistic, keep the same composition, objects and geometry.';
  const p = composeRecipePrompt(recipe({ feature: 'scan', style: winter, light: 'day', outside: 'none' }), '');
  const order = [
    'Image 1 is a 3D scan of a real place (the sketch), seen through a rectilinear 90° lens.',
    TASK_LOOK, GEOMETRY_LOCK, NO_ADD_LOOK, LIVED_IN, MATERIALS_LOOK, SCAN, `Look: ${winter} ${LOOK_RULE}`, LIGHT_LOOK, ANTI_GLARE_LOOK,
    `${OUTSIDE.none} ${OUTSIDE_LOOK}`, OUTPUT,
  ];
  let at = -1;
  for (const block of order) {
    const i = p.indexOf(block);
    assert.ok(i > at, `block out of order or missing: ${block.slice(0, 50)}`);
    at = i;
  }
  // Ни задачи фотографа недвижимости, ни дневного света, ни запрета на дымку и новые лампы — они спорили бы с образом.
  for (const block of [TASK, NO_ADD, MATERIALS, ANTI_GLARE, ...Object.values(LIGHT), ...Object.values(LIGHT_EXTERIOR)]) {
    assert.ok(!p.includes(block), block.slice(0, 50));
  }
  assert.doesNotMatch(p, /architectural photographer|real-estate|no bloom|no haze|Keep the colours of image 1|Finishes and style|Scene facts/);
  assert.doesNotMatch(p, /\blamps\b(?! and windows already)/, 'lamps are only mentioned as the ones already in image 1');
  // Замок геометрии и «без бликов» остаются.
  assert.match(p, /Straight lines stay perfectly straight/);
  assert.match(p, /exactly the same camera position, direction and field of view/);
  assert.match(p, /No glare, no bright white blobs, no blown-out highlights, no lens flare/);
  assert.match(p, /nothing new on plain walls, floors, ceilings or ground/);
  assert.match(p, /never changes the camera, the framing or the geometry/);

  // Ночь с фонарями: свет — только из того, что уже есть, или из‑за кадра; объектов не прибавляется.
  const night = composeRecipePrompt(recipe({ feature: 'scan', style: 'Show this same scene at night with warm street lights and soft lamps', light: 'evening' }), 'Courtyard, 12 x 8 m.');
  assert.match(night, /Look: Show this same scene at night with warm street lights and soft lamps\. The look may change the light, time of day/);
  assert.match(night, /Light may glow from lamps and windows already in image 1 or fall in from outside the frame/);
  assert.ok(!night.includes(LIGHT.evening));
  assert.match(night, /Scene facts: Courtyard, 12 x 8 m\./);
  // Как в игре: объёмный свет — можно, если его просит образ, но не гуще, чем видно каждую грань.
  const game = composeRecipePrompt(recipe({ feature: 'scan', style: 'cinematic AAA video game screenshot: dramatic lighting, volumetric light', allowDecor: false }), '');
  assert.match(game, /light beams only where the look asks for them, and never thick enough to hide an edge of image 1/);
  assert.ok(!game.includes(LIVED_IN));

  // Скан улицы в образе: фасад и участок без изменений, газон и деревья — в сезоне образа, за участком — то же время суток.
  const street = composeRecipePrompt(recipe({ feature: 'scan', view: 'exterior', style: 'winter with fresh snow', outside: 'sketch', fix: 'a new tree appeared' }), '');
  assert.ok(street.includes(EXTERIOR_LOOK) && street.includes(LIVED_IN_EXTERIOR) && !street.includes(MATERIALS_LOOK) && !street.includes(EXTERIOR));
  assert.ok(street.includes(`${OUTSIDE_EXTERIOR.sketch} ${OUTSIDE_LOOK}`));
  assert.match(street, /The previous attempt failed an automatic check: a new tree appeared\. Fix this\./);

  // Без образа скан идёт по общим правилам; образ у других функций — только отделка, не свет и не погода.
  const plain = composeRecipePrompt(recipe({ feature: 'scan' }), '');
  assert.ok(plain.includes(TASK) && plain.includes(ANTI_GLARE) && !plain.includes(TASK_LOOK));
  const room = composeRecipePrompt(recipe({ style: 'winter with fresh snow' }), '');
  assert.ok(room.includes(TASK) && room.includes(LIGHT.day) && !room.includes(TASK_LOOK) && !room.includes(LOOK_RULE));
  assert.match(room, /Finishes and style \(materials and colours only, never the geometry\): winter with fresh snow\./);
  // Образ не проносит «equirectangular».
  assert.doesNotMatch(composeRecipePrompt(recipe({ feature: 'scan', style: 'an equirectangular winter' }), ''), /equi-?rectangular/i);
});

test('composeRecipePrompt: edit and fix blocks', () => {
  const edit = composeRecipePrompt(recipe({ feature: 'room-edit', edit: 'make the sofa green velvet.' }), '');
  assert.match(edit, /Change only the marked area \(inside the red circle, or the white area of the mask\): make the sofa green velvet\. Remove the red circle completely\. Everything else stays exactly as in image 1\./);
  assert.match(edit, /Apart from the requested change: Do not add/);
  assert.ok(!composeRecipePrompt(recipe(), '').includes('Change only the marked area'));

  const fix = composeRecipePrompt(recipe({ fix: 'The left wall edge moved; keep every wall where image 1 has it', attempt: 2 }), '');
  assert.match(fix, /The previous attempt failed an automatic check: The left wall edge moved; keep every wall where image 1 has it\. Fix this\./);
  assert.ok(fix.indexOf('Fix this.') < fix.indexOf(OUTPUT));
  assert.ok(!composeRecipePrompt(recipe(), '').includes('previous attempt'));
});

test('composeRecipePrompt: image numbers for the role-captioned references', () => {
  const p = composeRecipePrompt(recipe({ roles: ['lines', 'anchor', 'product', 'product'] }), '');
  assert.match(p, /Image 2 is an exact line drawing of image 1: every edge in your photo must lie exactly on these lines\./);
  assert.match(p, /Image 3 is an approved photo of another view of the same home: use exactly its materials, colours, light and photographic style\./);
  assert.match(p, /Images 4–5 show the real products placed here: match their shape, colour and material\./);
  assert.ok(p.indexOf('Image 2 ') < p.indexOf('Image 3 ') && p.indexOf('Image 3 ') < p.indexOf('Images 4–5'));

  const mixed = composeRecipePrompt(recipe({ roles: ['product', 'outside', 'product', 'mask'] }), '');
  assert.match(mixed, /Images 2 and 4 show the real products/);
  assert.match(mixed, /Image 3 shows the real view outside: what is seen through the windows must match it\./);
  assert.match(mixed, /Image 5 is a mask: white marks the only area you may change\./);
  assert.match(composeRecipePrompt(recipe({ roles: ['product'] }), ''), /Image 2 shows a real product placed here/);
  assert.ok(!composeRecipePrompt(recipe(), '').includes('Image 2'));
  // Неизвестная роль (null после normalizeRecipe) — без подписи, номера остальных не сдвигаются.
  const gap = composeRecipePrompt(normalizeRecipe({ v: 1, feature: 'room', roles: ['lines', 'depth', 'anchor'] }), '');
  assert.match(gap, /Image 2 is an exact line drawing/);
  assert.match(gap, /Image 4 is an approved photo/);
  assert.ok(!gap.includes('Image 3'));
});

test('composeRecipePrompt: exterior with outside none keeps the plot alive', () => {
  const text = composeRecipePrompt(recipe({ view: 'exterior', outside: 'none' }), '');
  assert.ok(text.includes(EXTERIOR) && text.includes(OUTSIDE_EXTERIOR.none));
  assert.ok(!text.includes(OUTSIDE.none), 'the interior none rule forbids the garden and contradicts EXTERIOR');
  assert.doesNotMatch(text, /add no landscape, garden/);
  assert.match(OUTSIDE_EXTERIOR.none, /lawn, trees and paths of the plot itself stay/);
});

test('composeRecipePrompt: facts truncated, style and setting kept, never equirectangular', () => {
  const long = composeRecipePrompt(recipe(), 'f'.repeat(20_000));
  assert.ok(long.includes(`Scene facts: ${'f'.repeat(MAX_FACTS)}\n`));
  assert.ok(!long.includes('f'.repeat(MAX_FACTS + 1)));
  assert.ok(!composeRecipePrompt(recipe(), '').includes('Scene facts'));
  const styled = composeRecipePrompt(recipe({ style: 'Scandinavian: light oak, linen', setting: 'a pine forest plot' }), '');
  assert.match(styled, /never the geometry\): Scandinavian: light oak, linen\./);
  assert.match(styled, /Setting: a pine forest plot\./);
  const sneaky = composeRecipePrompt(recipe({ style: 'Equirectangular look', edit: 'an equi-rectangular view', fix: 'equirectangular' }), 'An EQUIRECTANGULAR room');
  assert.doesNotMatch(sneaky, /equi-?rectangular/i);
  for (const feature of ['live360', 'street360', 'walk', 'house360']) {
    for (const view of ['interior', 'exterior']) assert.doesNotMatch(composeRecipePrompt(recipe({ feature, view }), 'x'), /equirectangular/i);
  }
});

test('composeRecipePrompt: room edit treats image 1 as a finished photo, not a sketch', () => {
  const edit = composeRecipePrompt(recipe({ feature: 'room-edit', roles: ['product'], edit: 'put this lamp on the side table', light: 'evening', style: 'Japandi' }),
    'Image 1 is a finished photorealistic photo of this room; the red circle marks the only area to change. Living room 5 x 4 m.');
  assert.match(edit, /^Image 1 is a finished photograph of a real interior, seen through a rectilinear 90° lens; the red circle marks the only area to change\. Image 2 shows a real product placed here/);
  assert.doesNotMatch(edit, /exact 3D render|the sketch|Turn image 1 into/);
  // Ничего, что перерисовало бы фото целиком: ни задачи «эскиз → фото», ни материалов, стиля, света сцены, вида за окном.
  for (const block of [TASK, MATERIALS, LIVED_IN, LIGHT.evening, LIGHT.day, OUTSIDE.sketch]) assert.ok(!edit.includes(block), block.slice(0, 40));
  assert.doesNotMatch(edit, /Finishes and style/);
  // Остаются: правка на месте, замок геометрии, «ничего сверх просьбы», свет как у фото, без бликов, что менять.
  const order = [EDIT_TASK, GEOMETRY_LOCK, `Apart from the requested change: ${NO_ADD}`, EDIT_LIGHT, ANTI_GLARE,
    'Change only the marked area (inside the red circle, or the white area of the mask): put this lamp on the side table.', 'Scene facts:', OUTPUT];
  let at = 0;
  for (const part of order) {
    const i = edit.indexOf(part, at);
    assert.ok(i >= at, `${part.slice(0, 40)} in order`);
    at = i + part.length;
  }
  // Без текста правки — что менять, говорят образец и факты; исправление после проверки остаётся.
  const bare = composeRecipePrompt(recipe({ feature: 'room-edit', fix: 'Keep everything outside the red circle exactly as in image 1' }), '');
  assert.ok(bare.includes(`: ${EDIT_DEFAULT}. Remove the red circle completely.`));
  assert.match(bare, /The previous attempt failed an automatic check: Keep everything outside the red circle exactly as in image 1\. Fix this\./);
  assert.match(composeRecipePrompt(recipe({ feature: 'room-edit', view: 'exterior', edit: 'a red door' }), ''), /^Image 1 is a finished photograph of a real house and its plot.*Apart from the requested change: Do not add, remove, move or resize anything: no new windows, doors, buildings/s);
});

test('MAX_PROMPT_CHARS bounds every recipe prompt (the frame price shown in the app)', () => {
  // Случайные наборы ролей (повторы, товары вразбивку), дробный угол объектива, все поля по максимуму.
  const all = ['lines', 'outside', 'anchor', 'mask', 'product'];
  let seed = 7;
  const next = () => { seed = (seed * 1_103_515_245 + 12_345) % 2_147_483_648; return seed; };
  for (const feature of FEATURES) {
    for (const view of VIEWS) {
      for (let k = 0; k < 60; k++) {
        const roles = Array.from({ length: 1 + (next() % 8) }, () => all[next() % all.length]);
        const fov = 30 + (next() % 900) / 10;
        // «Что за окном», свет и обжитость — тоже любые (у скана улицы в образе самый длинный — «как на эскизе»).
        const outside = ['sketch', 'plain', 'none'][k % 3], light = ['day', 'golden', 'evening'][next() % 3], allowDecor = next() % 2 === 0;
        const r = normalizeRecipe({ v: 1, feature, view, roles, fov, outside, light, allowDecor, style: 's'.repeat(5000), setting: 'p'.repeat(5000), edit: 'e'.repeat(5000), fix: 'f'.repeat(5000) });
        const text = composeRecipePrompt({ ...r, roles: alignRoles(r.roles, 8) }, 'x'.repeat(50_000));
        assert.ok(text.length <= MAX_PROMPT_CHARS, `${feature} ${view} ${roles} ${fov}: ${text.length} > ${MAX_PROMPT_CHARS}`);
      }
    }
  }
  // Все роли по 8 и каждый вариант «что за окном» — без случайности.
  for (const feature of FEATURES) {
    for (const view of VIEWS) {
      for (const role of all) {
        for (const outside of ['sketch', 'plain', 'none']) {
          const r = normalizeRecipe({ v: 1, feature, view, roles: Array(8).fill(role), fov: 100.5, outside, style: 's'.repeat(400), setting: 'p'.repeat(400), edit: 'e'.repeat(600), fix: 'f'.repeat(600) });
          const text = composeRecipePrompt(r, 'x'.repeat(MAX_FACTS));
          assert.ok(text.length <= MAX_PROMPT_CHARS, `${feature} ${view} ${role} ${outside}: ${text.length} > ${MAX_PROMPT_CHARS}`);
        }
      }
    }
  }
  assert.ok(MAX_PROMPT_CHARS > MAX_FACTS + 2_000 && MAX_PROMPT_CHARS < 16_000);
});
