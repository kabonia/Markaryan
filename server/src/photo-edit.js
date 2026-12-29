// «Добавь на фото»: просьба что‑то добавить или поменять на настоящем снимке комнаты, дома или двора.
// Прежние просьбы звали движок делать «визуализацию» — он ставил уменьшенную мебель, включал лампы и добавлял каталожный декор.
// Здесь результат — тот же снимок тем же телефоном: у нового свои настоящие размеры, а свет, тени и шум — как у всего кадра.
// Приложение с сборки 304 присылает такой текст само (Core/RealPhotoEdit.swift); у прежних сборок его собирает сервер.

const ROOM = {
  isNew: "WHAT IS NEW is physically there, at true size: measure it against the door (about 200 cm high), the sockets and the radiator of image 1."
    + ' Usual sizes: sofa 210 cm wide and 85 cm high, armchair 85 cm wide, coffee table 45 cm high, dining table 75 cm, floor lamp 160 cm, wardrobe 220 cm, 55-inch TV 123 cm wide.'
    + ' It stands where a sensible owner would put it: against a free wall or in a free corner; unless asked, it does not block a door, a window or a radiator.'
    + ' It stands on the floor or hangs on the wall in the perspective of image 1, and nearer things cover it.'
    + " It is an ordinary shop-bought thing or ordinary tradesman's work: seams, slight creases, a little unevenness."
    + ' Only what was asked for: no extra cushions, books, vases, plants or lamps.',
  light: 'LIT BY THIS ROOM ONLY, unless the light itself was asked to change: the same light direction, colour and softness as on the things already in image 1;'
    + ' its shadow falls the same way as theirs, with a dark contact line where it touches the floor or the wall and a weak reflection if the floor shines. New lamps are switched off.',
  rest: 'framing, walls and their marks, floor and its scratches, ceiling, windows and the view outside, doors, radiators, pipes, sockets',
};
const HOUSE = {
  isNew: 'WHAT IS NEW is physically there, at true size: measure it against the front door (about 200 cm high) and the windows of image 1.'
    + ' It stands where a sensible owner would put it: on free ground beside the house; unless asked, it does not block a window, a door or a path.'
    + ' It follows the shape of this house and the slope and unevenness of this ground, in the perspective of image 1; grass, soil and leaves meet its base, and nearer things cover it.'
    + " It is ordinary tradesman's work or an ordinary shop-bought thing: real boards, joints and fixings, slight unevenness."
    + ' Only what was asked for: no extra decor, flowers or lights.',
  light: 'LIT BY THIS SKY ONLY, unless the light itself was asked to change: the same weather, season, light direction, colour and softness as on the things already in image 1;'
    + ' its shadow falls the same way as theirs, with a dark contact line where it meets the ground.',
  rest: 'framing, the shape and size of the house and its roof, every window and door in its place, the ground and its patches, sky, trees, fence',
};

/** Инструкция к правке настоящего снимка. `place` — что снято, `wish` — что сделать (по‑английски). */
export function realPhotoPrompt({ place, wish, style = '', outdoors = false }) {
  const words = outdoors ? HOUSE : ROOM;
  const done = [String(wish || '').trim().replace(/[\s.]+$/, ''), style ? `in the spirit of ${style}` : ''].filter(Boolean).join(', ');
  return [
    `Image 1 is an unedited phone photo of a real ${place}. Return the photo the same phone would take from the same spot a little later, after exactly this has really been done there: ${done}.`,
    words.isNew,
    words.light,
    'THE SAME CAMERA: the same exposure, white balance, contrast, sharpness, noise and shadow depth as the rest of the photo.'
      + ' What is new is not brighter, cleaner, sharper or more saturated than what stands beside it. Not a render, not a catalogue picture.',
    `EVERYTHING ELSE IS IMAGE 1, at the same pixels: ${words.rest} and every thing already there, each in its own place; only a loose thing standing exactly where the new one goes is moved aside.`
      + ' Where something was taken away, the floor and the wall behind it are seen. Nothing else is tidied up, repainted, relit or improved. No people, no text, no watermark.',
  ].join('\n\n');
}

/** Просьба уже собрана по этим правилам: свои правила точности к ней не нужны. */
export const isRealPhotoPrompt = (prompt) => /EVERYTHING ELSE IS IMAGE 1, at the same pixels/.test(String(prompt || ''));

const OLD_ROOM = /^Edit THIS photo of a ([^.]+?)\. Keep everything as it is — camera, geometry, furniture, finishes and light — and change ONLY what is requested below(?:, in the spirit of ([\s\S]+?))?\.(?: Requested: ([\s\S]+?)\.)? Do not change the room's geometry:/;
const OLD_YARD = /^Edit this photo of a house\. Add next to the house, on the ground: ([\s\S]+?)\. The house itself must stay exactly the same:/;
const OLD_HOUSE = /^Edit this photo of (a plot around a house|a house)\. Change: ([\s\S]+?)\. Keep the camera, perspective, the shape and proportions of the house/;

/** Просьба прежних сборок → нынешняя; не правка снимка — null. Свои материалы человека (в конце текста) остаются. */
export function photoEditPrompt(prompt) {
  const text = String(prompt || '');
  const goods = text.match(/\n\nCLIENT'S OWN MATERIALS[\s\S]*$/)?.[0] || '';
  const room = text.match(OLD_ROOM);
  if (room) {
    // Ни слова, ни стиля — менять нечего: пусть остаётся прежняя просьба.
    if (!room[2] && !room[3]) return null;
    return realPhotoPrompt({ place: room[1], wish: room[3] || 'a light refresh of the finishes and textiles', style: room[2], outdoors: /facade/i.test(room[1]) }) + goods;
  }
  const yard = text.match(OLD_YARD);
  if (yard) return realPhotoPrompt({ place: 'house with its yard', wish: `add next to the house, on the ground: ${yard[1]}`, outdoors: true }) + goods;
  const house = text.match(OLD_HOUSE);
  if (house) return realPhotoPrompt({ place: house[1] === 'a house' ? 'house' : 'plot around a house', wish: house[2], outdoors: true }) + goods;
  return null;
}
