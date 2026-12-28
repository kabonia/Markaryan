// node test/words.js — понимает ли сцена просьбы на четырёх языках (без браузера)
const fs = require('fs'), path = require('path'), { execFileSync } = require('child_process'), here = __dirname;
const out = path.join(require('os').tmpdir(), 'live-words.js');
execFileSync(path.join(here, '../node_modules/.bin/esbuild'), [path.join(here, '../src/build.js'), '--bundle', '--format=cjs', '--outfile=' + out, '--log-level=error']);
globalThis.window = { LIVE: JSON.parse(fs.readFileSync(path.join(here, 'villa.json'))) }; globalThis.navigator ??= {}; globalThis.innerWidth = 400; globalThis.innerHeight = 800; globalThis.devicePixelRatio = 1;
globalThis.document = { createElement: () => ({ getContext: () => new Proxy({}, { get: () => () => ({ addColorStop() { }, data: [] }) }), style: {} }), createElementNS: () => ({ addEventListener() { }, removeEventListener() { } }) };
const { parse } = require(out);
const want = [['беседка 4 на 5', 'gazebo', '4,5'], ['баня из бревна', 'bath', '', 'wood'], ['дом для гостей 6 на 8', 'guest', '6,8'], ['кирпичный забор', 'fence', '', 'brick'], ['домик на дереве', 'guest'], ['посади три берёзы', 'birch'],
  ['gazebo 4 by 5', 'gazebo', '4,5'], ['a log sauna', 'bath', '', 'wood'], ['stone barbecue', 'bbq', '', 'stone'], ['greenhouse six by three', 'greenhouse', '6,3'], ['dog house', 'dog'], ['swimming pool 8 x 4', 'pool', '8,4'], ['plant two pine trees', 'tree'], ['basketball court', 'sport'], ['brick garage', 'garage', '', 'brick'],
  ['cenador de 4 por 5', 'gazebo', '4,5'], ['piscina 8 por 4', 'pool', '8,4'], ['valla de madera', 'fence', '', 'wood'], ['invernadero', 'greenhouse'], ['caseta de perro', 'dog'],
  ['4乘5凉亭', 'gazebo', '4,5'], ['木质桑拿房', 'bath', '', 'wood'], ['泳池', 'pool'], ['铁围栏', 'fence', '', 'metal'], ['a spaceship', undefined], ['навес для лодки', 'canopy']];
let bad = 0; for (const [say, id, size, mat] of want) { const o = parse(say); if (o.id !== id || (size !== undefined && size !== '' && String(o.size) !== size) || (mat && o.mat !== mat)) { bad++; console.log('✗', say, JSON.stringify(o)); } }
console.log(bad ? `не понято: ${bad}` : `просьбы: ${want.length}, все поняты`); process.exit(bad ? 1 : 0);
