import assert from 'node:assert/strict';
import test from 'node:test';
import { isRealPhotoPrompt, photoEditPrompt, realPhotoPrompt } from '../src/photo-edit.js';
import { precisePrompt } from '../src/providers/images.js';

const TAIL = " Do not change the room's geometry: walls, corners, ceiling, windows and doors stay exactly where and as large as they are; vertical lines stay vertical; same framing, no crop or zoom."
  + " Quality of a top interior design studio's final visualisation (Corona / V-Ray, architectural photography): physically based materials.";
const refine = (wish, style = '') => 'Edit THIS photo of a living room. Keep everything as it is — camera, geometry, furniture, finishes and light — and change ONLY what is requested below'
  + `${style ? `, in the spirit of ${style}` : ''}.${wish ? ` Requested: ${wish}.` : ''}${TAIL}`;

test('«Доработать текущий» прежних сборок: просьба целиком на месте, «визуализации» больше нет', () => {
  const text = photoEditPrompt(refine('add a grey sofa. Keep exactly as in the photo: door, window'));
  assert.ok(text.startsWith('Image 1 is an unedited phone photo of a real living room.'));
  assert.ok(text.includes('really been done there: add a grey sofa. Keep exactly as in the photo: door, window.\n\n'));
  assert.ok(text.includes('the door (about 200 cm high)'));
  assert.doesNotMatch(text, /Corona|V-Ray|visualisation|studio's/);
});

test('Стиль без слов и слова со стилем', () => {
  assert.ok(photoEditPrompt(refine('add a rug', 'Scandinavian interior')).includes('done there: add a rug, in the spirit of Scandinavian interior.'));
  assert.ok(photoEditPrompt(refine('', 'Japandi')).includes('a light refresh of the finishes and textiles, in the spirit of Japandi.'));
  assert.equal(photoEditPrompt(refine('')), null);
});

test('Свои материалы человека остаются в конце просьбы', () => {
  const goods = "\n\nCLIENT'S OWN MATERIALS — mandatory. The first image is the scene to edit; image 2 — tile.";
  assert.ok(photoEditPrompt(refine('new tiles on the floor') + goods).endsWith(goods));
});

test('Дом и участок: свои слова про землю, небо и окна', () => {
  const yard = photoEditPrompt('Edit this photo of a house. Add next to the house, on the ground: timber deck terrace. The house itself must stay exactly the same: walls, colours, materials, roof, windows and doors do not change. Keep the camera and perspective and everything already standing in the yard. Photorealistic architectural photography: natural daylight.');
  assert.ok(yard.startsWith('Image 1 is an unedited phone photo of a real house with its yard.'));
  assert.ok(yard.includes('done there: add next to the house, on the ground: timber deck terrace.'));
  const plot = photoEditPrompt('Edit this photo of a plot around a house. Change: neat lawn. Keep the camera, perspective, the shape and proportions of the house, the roof, windows and doors in the same places. Photorealistic architectural photography: natural daylight.');
  assert.ok(plot.startsWith('Image 1 is an unedited phone photo of a real plot around a house.'));
  for (const text of [yard, plot]) {
    assert.ok(text.includes('LIT BY THIS SKY ONLY'));
    assert.doesNotMatch(text, /architectural photography|sockets/);
  }
});

test('Другие просьбы не трогаем', () => {
  for (const text of ['', 'Turn THIS exact 3D render of a kitchen into a photo', 'Edit this photo. Inside the red circle: a lamp', undefined]) assert.equal(photoEditPrompt(text), null);
});

test('Готовая просьба уходит движку без второго набора правил', () => {
  const text = realPhotoPrompt({ place: 'bedroom', wish: 'add a wardrobe.' });
  assert.ok(text.includes('done there: add a wardrobe.\n'));
  assert.ok(isRealPhotoPrompt(text));
  assert.equal(precisePrompt(text), text);
  assert.equal(precisePrompt(refine('add a grey sofa')), photoEditPrompt(refine('add a grey sofa')));
});
