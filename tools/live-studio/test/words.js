// node test/words.js — понимает ли сцена просьбы на четырёх языках (без браузера)
const fs = require('fs'), path = require('path'), { execFileSync } = require('child_process'), here = __dirname;
const out = path.join(require('os').tmpdir(), 'live-words.js');
execFileSync(path.join(here, '../node_modules/.bin/esbuild'), [path.join(here, '../src/words.js'), '--bundle', '--format=cjs', '--outfile=' + out, '--log-level=error']);
globalThis.window = { LIVE: JSON.parse(fs.readFileSync(path.join(here, 'villa.json'))) }; globalThis.navigator ??= {}; globalThis.innerWidth = 400; globalThis.innerHeight = 800; globalThis.devicePixelRatio = 1;
globalThis.document = { createElement: () => ({ getContext: () => new Proxy({}, { get: () => () => ({ addColorStop() { }, data: [] }) }), style: {} }), createElementNS: () => ({ addEventListener() { }, removeEventListener() { } }) };
const { parse, understand, HINT } = require(out);
let bad = 0, count = 0; const miss = (say, got) => { bad++; console.log('✗', say, JSON.stringify(got)); };

// готовая постройка: [просьба, что, размер, материал, высота, длина]
for (const [say, id, size, mat, h, len] of [['беседка 4 на 5', 'gazebo', '4,5'], ['баня из бревна', 'bath', '', 'wood'], ['дом для гостей 6 на 8', 'guest', '6,8'], ['кирпичный забор', 'fence', '', 'brick'], ['посади три берёзы', 'birch'], ['посади дерево', 'birch'], ['посади пять сосен', 'tree'], ['три ёлки', 'tree'], ['посади ели', 'tree'], ['пять елей', 'tree'], ['каркасный бассейн', 'pool'], ['костёр', 'firepit'], ['арку у входа', 'arch'], ['изгородь из дерева', 'fence', '', 'wood'], ['сосновая баня', 'bath', '', 'wood'], ['домик из дерева', 'guest', '', 'wood'], ['дубовая скамейка', 'bench'], ['дом для собаки', 'dog'],
  ['забор высотой 2 метра', 'fence', '', '', 2, null], ['забор 50 метров', 'fence', '', '', null, 50], ['забор 40 метров высотой 1,8', 'fence', '', '', 1.8, 40], ['дорожка 20 метров', 'path', '', '', null, 20], ['забор со столбами', 'fence'], ['построй дом из кирпича', 'guest', '', 'brick'],
  ['gazebo 4 by 5', 'gazebo', '4,5'], ['a log sauna', 'bath', '', 'wood'], ['stone barbecue', 'bbq', '', 'stone'], ['greenhouse six by three', 'greenhouse', '6,3'], ['dog house', 'dog'], ['house for a dog', 'dog'], ['swimming pool 8 x 4', 'pool', '8,4'], ['plant two pine trees', 'tree'], ['basketball court', 'sport'], ['brick garage', 'garage', '', 'brick'], ['wooden fence', 'fence', '', 'wood'],
  ['cenador de 4 por 5', 'gazebo', '4,5'], ['piscina 8 por 4', 'pool', '8,4'], ['valla de madera', 'fence', '', 'wood'], ['invernadero', 'greenhouse'], ['caseta de perro', 'dog'],
  ['4乘5凉亭', 'gazebo', '4,5'], ['木质桑拿房', 'bath', '', 'wood'], ['泳池', 'pool'], ['铁围栏', 'fence', '', 'metal']]) {
  count++; const o = parse(say);
  if (o.id !== id || o.like || (size && String(o.size) !== size) || (mat && o.mat !== mat) || (h !== undefined && (o.h ?? null) !== h) || (len !== undefined && (o.len ?? null) !== len)) miss(say, o);
}
// в готовых такого нет – к ИИ; второе – похожая готовая, если есть
for (const [say, like] of [['a spaceship'], ['домик на дереве'], ['tree house'], ['casa del árbol'], ['树屋'], ['стол из дерева'], ['летняя кухня из дерева'], ['колодец из дерева'], ['садовая мебель'], ['мебель на террасу'], ['сосед'], ['живая изгородь'], ['две грядки', 'bed'], ['домик для детей на сваях'], ['навес для лодки', 'canopy'], ['арка с лавкой', 'arch'], ['баня с террасой', 'bath'], ['беседка с мангалом', 'gazebo'], ['arch with a bench', 'arch'], ['带长椅的拱门', 'arch']]) {
  count++; const o = parse(say); if (o.id !== like || !!o.like !== !!like) miss(say, o);
}
// остальное, что сцена умеет словами
const where = { floors: 2, rooms: [['Спальня 1', 'Bedroom 1'], ['Спальня 2', 'Bedroom 2'], ['Кухня', 'Kitchen']], selected: false, built: ['pool'] };
for (const [say, want] of [['снять крышу', 'view 1'], ['сними крышу', 'view 1'], ['покажи без крыши', 'view 1'], ['верни крышу', 'view 2'], ['take off the roof', 'view 1'], ['quita el tejado', 'view 1'], ['打开屋顶', 'view 1'], ['второй этаж', 'view 1'], ['1 этаж', 'view 0'], ['баня в 2 этажа', 'build bath'], ['весь дом', 'view 2'],
  ['покажи кухню', 'room 2'], ['покажи спальню 2', 'room 1'], ['войти в спальню', 'room 0'], ['show the kitchen', 'room 2'], ['зима', 'season winter'], ['рентген', 'xray'], ['фасад из дерева', 'facade slats'], ['дом из кирпича', 'facade brick'], ['поменяй фасад', 'facade'], ['домик из дерева', 'build guest'], ['гостевой дом из дерева', 'build guest'], ['построй дом из камня', 'build guest'],
  ['убери баню', 'remove bath'], ['убери забор', 'remove fence'], ['удали', 'remove'], ['remove the pool', 'remove pool'], ['сделай больше', 'act +'], ['сделай бассейн больше', 'act + pool'], ['покажи бассейн', 'show pool'], ['повыше забор', 'build fence'], ['a spaceship', 'invent'], ['навес для лодки', 'invent canopy']]) {
  count++; const w = understand(say, where), got = [w.do, w.act, w.n ?? w.room ?? w.season ?? w.mat ?? w.id ?? w.o?.id ?? w.like?.id].filter(x => x !== undefined && x !== '').join(' '); if (got !== want) miss(say, w);
}
// подсказки самой сцены никогда не ведут к платной сборке
for (const [, say] of HINT) { count++; const w = understand(say, where); if (w.do === 'invent') miss('подсказка: ' + say, w); }
console.log(bad ? `не понято: ${bad}` : `просьбы: ${count}, все поняты`); process.exit(bad ? 1 : 0);
