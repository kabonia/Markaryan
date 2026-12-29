// «Пусть выберет семья» (/v) и «Гуляем вместе» (/g): маршруты настоящего сервера, голоса, закрытие, живое соединение.
import test from 'node:test';
import assert from 'node:assert/strict';
import { install, startServer, until } from './with-server.js';

const jpeg = (n) => Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(2000 + n, n)]).toString('base64');
const post = (body, headers = {}) => ({ method: 'POST', headers: { 'Content-Type': 'application/json', ...headers }, body: JSON.stringify(body) });
const who = (n) => `browser-number-${String(n).padStart(6, '0')}`;

test('семья выбирает: страница, сердечки, победитель виден хозяину, чужому — нет, закрытая не открывается', async (t) => {
  const server = await startServer(t);
  const api = (path, n, options = {}) => fetch(`${server.base}${path}`, { ...options, headers: { 'X-Install-ID': install(n), 'X-App-Version': '9.9 (999)', ...options.headers } });
  const object = '11111111-2222-4333-8444-555555555555';
  const body = { title: 'Гостиная <i>', lang: 'ru', options: [{ image: jpeg(1), name: 'Скандинавский', price: 512_300.4 }, { image: jpeg(2), name: 'Лофт' }, { image: 'нет', name: 'x' }] };
  const made = await (await api('/v1/share/vote', 1, post(body, { 'X-Object-ID': object }))).json();
  assert.match(made.id, /^[A-Za-z0-9_-]{12}$/);

  const page = await fetch(`${server.base}/v/${made.id}`);
  const text = await page.text();
  assert.equal(page.status, 200);
  assert.match(text, /Гостиная &lt;i&gt;/);
  assert.match(text, /Скандинавский/);
  assert.match(text, /≈ 512\s300 ₽/);
  assert.equal([...text.matchAll(/<button/g)].length, 2);
  assert.equal((await fetch(`${server.base}/v/${made.id}/1.jpg`)).headers.get('content-type'), 'image/jpeg');
  assert.equal((await fetch(`${server.base}/v/${made.id}/2.jpg`)).status, 404);

  const like = (n, likes) => fetch(`${server.base}/v/${made.id}/like`, post({ who: who(n), likes }));
  assert.equal((await like(1, [0, 1])).status, 200);
  assert.equal((await like(2, [1, 7, 'x'])).status, 200);
  await like(3, [0]);
  await like(3, []); // передумал
  await like(2, [1]); // второй раз тот же браузер — голос один
  assert.equal((await fetch(`${server.base}/v/${made.id}/like`, post({ who: 'коротко', likes: [0] }))).status, 400);
  const seen = await (await api(`/v1/share/vote/${made.id}`, 1)).json();
  assert.deepEqual([seen.hearts, seen.people, seen.closed], [[1, 2], 2, false]);
  assert.equal((await api(`/v1/share/vote/${made.id}`, 2)).status, 403);

  const list = await (await api(`/v1/share/links?object=${object}`, 1)).json();
  const link = list.links.find((l) => l.kind === 'vote' || l.type === 'vote');
  assert.ok(link, JSON.stringify(list));
  assert.equal((await api('/v1/share/links/close', 1, post({ key: link.key, object }))).status, 200);
  assert.equal((await fetch(`${server.base}/v/${made.id}`)).status, 410);
  assert.equal((await like(4, [0])).status, 404);
  assert.equal((await (await api(`/v1/share/vote/${made.id}`, 1)).json()).closed, true);
  // Один вариант выбирать не из чего.
  assert.equal((await api('/v1/share/vote', 1, post({ options: [{ image: jpeg(1) }] }))).status, 400);
});

test('гуляем вместе: приглашение, планы, двое видят и слышат друг друга, ушедшего видно, лишнее не пересылается', { skip: typeof WebSocket === 'undefined' }, async (t) => {
  const server = await startServer(t);
  const api = (path, options = {}) => fetch(`${server.base}${path}`, { ...options, headers: { 'X-Install-ID': install(5), 'X-App-Version': '9.9 (999)', ...options.headers } });
  const plans = JSON.stringify({ rooms: [{ name: 'Кухня' }] });
  const made = await (await api('/v1/share/together', post({ title: 'Наш дом', lang: 'ru', plans }))).json();
  assert.match(await (await fetch(`${server.base}/g/${made.id}`)).text(), new RegExp(`smetapro://together/${made.id}`));
  assert.equal((await fetch(`${server.base}/g/AAAAAAAAAAAA`)).status, 404);
  assert.equal((await api('/v1/share/together/AAAAAAAAAAAA')).status, 410);
  const got = await (await api(`/v1/share/together/${made.id}`)).json();
  assert.equal(got.plans, plans);

  const join = (name) => {
    const socket = new WebSocket(`${server.base.replace('http', 'ws')}/g/${made.id}/live?name=${encodeURIComponent(name)}`);
    socket.binaryType = 'arraybuffer';
    const heard = [], sound = [];
    socket.onmessage = (e) => (typeof e.data === 'string' ? heard.push(JSON.parse(e.data)) : sound.push(Buffer.from(e.data)));
    return { socket, heard, sound };
  };
  const anna = join('Анна');
  assert.ok(await until(() => anna.heard.length));
  assert.deepEqual([anna.heard[0].t, anna.heard[0].you, anna.heard[0].people], ['hello', 1, []]);
  const ivan = join('Иван');
  assert.ok(await until(() => ivan.heard.length && anna.heard.length > 1));
  assert.deepEqual(ivan.heard[0].people, [{ who: 1, name: 'Анна' }]);
  assert.deepEqual(anna.heard[1], { t: 'joined', who: 2, name: 'Иван' });

  ivan.socket.send(JSON.stringify({ t: 'pose', x: 1.5, z: 2, yaw: 0.4, who: 9 }));
  ivan.socket.send(JSON.stringify({ t: 'чужое' }));
  ivan.socket.send('не json');
  ivan.socket.send(new Uint8Array([7, 8, 9]));
  assert.ok(await until(() => anna.sound.length && anna.heard.length > 2));
  assert.deepEqual(anna.heard[2], { t: 'pose', x: 1.5, z: 2, yaw: 0.4, who: 2 }); // номер ставит сервер
  assert.equal(anna.heard.length, 3);
  assert.deepEqual([...anna.sound[0]], [2, 7, 8, 9]);
  assert.equal(ivan.sound.length, 0); // себя не слышно

  ivan.socket.close();
  assert.ok(await until(() => anna.heard.some((m) => m.t === 'left')));
  assert.deepEqual(anna.heard.at(-1), { t: 'left', who: 2 });
  const third = join('Пётр');
  assert.ok(await until(() => third.heard.length));
  assert.equal(third.heard[0].you, 2); // место освободилось
  third.socket.close();
  anna.socket.close();
});
