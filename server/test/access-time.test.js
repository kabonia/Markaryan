// Доступ на время и «кто что поправил»: день вышел — человек и ссылка закрываются сами; журнал правок — чья, когда и каких
// записей, без содержимого; наклейка на щиток — страница без денег, которую можно обновлять, не меняя адреса.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const { config } = await import('../src/config.js');
const dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'access-time-'));
config.dataDir = dataDir;
test.after(() => fs.rmSync(dataDir, { recursive: true, force: true }));
const sync = await import('../src/object-sync.js');
const links = await import('../src/links.js');
const shares = await import('../src/shares.js');
const crew = await import('../src/crew.js');
const passport = await import('../src/passport.js');
const erase = await import('../src/erase.js');

const id = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const OWNER = id(1), ANNA = id(2), IVAN = id(3), STRANGER = id(4);
const HOME = 'AAAAAAAA-0000-4000-8000-00000000000A';
const home = (extra = {}) => ({ id: HOME, passport: { name: 'Квартира' }, ...extra });
const refused = (code) => (error) => error.code === code;
const { errorBody } = await import('../src/util.js');
const fresh = () => { config.dataDir = fs.mkdtempSync(path.join(dataDir, 'case-')); };
const DAY = 86_400_000;
const later = (ms) => new Date(Date.now() + ms).toISOString();
/** Время идёт вперёд только для `run`. */
function after(ms, run) { const now = Date.now; Date.now = () => now() + ms; try { return run(); } finally { Date.now = now; } }

test('доступ до пятницы: в назначенный день человек выходит сам, код меняется, остальные работают дальше', () => {
  fresh();
  const { code } = sync.share(OWNER, { workspace: home(), name: 'Олег' });
  sync.get(ANNA, code); sync.rename(ANNA, code, { name: 'Анна' });
  sync.get(IVAN, code); sync.rename(IVAN, code, { name: 'Иван' });
  const ivan = sync.people(OWNER, code).people.find((p) => p.name === 'Иван').id;
  assert.throws(() => sync.limit(ANNA, code, { person: ivan, until: later(DAY) }), refused('not_owner'));
  assert.throws(() => sync.limit(OWNER, code, { person: ivan, until: later(-DAY) }), refused('bad_day'));
  assert.throws(() => sync.limit(OWNER, code, { person: ivan, until: later(500 * DAY) }), refused('bad_day'));
  assert.throws(() => sync.limit(OWNER, code, { person: 'нет', until: later(DAY) }), refused('no_person'));
  const until = later(3 * DAY);
  assert.equal(sync.limit(OWNER, code, { person: ivan, until }).people.find((p) => p.id === ivan).until, until);
  assert.equal(after(2 * DAY, () => sync.people(IVAN, code)).people.length, 3, 'срок не вышел — всё открыто');
  after(4 * DAY, () => {
    // Прежнее приложение читает `code`, новое — ещё и `why`: срок вышел, а не хозяин закрыл.
    assert.throws(() => sync.get(IVAN, code), (e) => errorBody(e).code === 'removed' && errorBody(e).why === 'expired' && /время доступа/i.test(e.message));
    const list = sync.people(OWNER, code);
    assert.notEqual(list.code, code);
    assert.deepEqual(list.people.map((p) => p.name), ['Олег', 'Анна']);
    assert.equal(sync.get(ANNA, code).members, 2, 'Анна прежним кодом работает');
    assert.throws(() => sync.get(STRANGER, code), refused('code_changed'));
    // Позвали снова новым кодом — вошёл, прежний срок забыт.
    assert.equal(sync.get(IVAN, list.code).people.find((p) => p.me).until, null);
    // Анну хозяин убрал сам — это уже не срок.
    sync.remove(OWNER, list.code, { person: list.people[1].id });
    assert.throws(() => sync.get(ANNA, code), (e) => errorBody(e).code === 'removed' && !errorBody(e).why);
  });
});

test('продлить и снять срок', () => {
  fresh();
  const { code } = sync.share(OWNER, { workspace: home() });
  sync.get(IVAN, code);
  const ivan = sync.people(OWNER, code).people.find((p) => !p.me).id;
  sync.limit(OWNER, code, { person: ivan, until: later(DAY) });
  sync.limit(OWNER, code, { person: ivan, until: later(10 * DAY) });
  assert.equal(after(5 * DAY, () => sync.get(IVAN, code)).members, 2);
  assert.equal(sync.limit(OWNER, code, { person: ivan, until: null }).people.find((p) => p.id === ivan).until, null);
  assert.equal(after(50 * DAY, () => sync.get(IVAN, code)).members, 2);
});

test('кто что поправил: чья правка и каких записей; обмен без правок в журнал не попадает', () => {
  fresh();
  const { code } = sync.share(OWNER, { workspace: home({ stamps: { 'task:1': 10 } }), name: 'Олег' });
  sync.get(ANNA, code); sync.rename(ANNA, code, { name: 'Анна' });
  sync.put(ANNA, code, { baseVersion: 1, workspace: home({ stamps: { 'task:1': 10 }, title: 'Дом' }) });
  assert.deepEqual(sync.people(OWNER, code).log, []);
  sync.put(ANNA, code, { baseVersion: 2, workspace: home({ stamps: { 'task:1': 12, 'plan:7': 11 }, deletedIDs: { 'diary:3': 11 } }) });
  const [last] = sync.people(OWNER, code).log;
  assert.deepEqual([last.by.name, last.by.me, last.by.owner, last.v, last.what], ['Анна', false, false, 3, ['task:1', 'plan:7', '-diary:3']]);
  // Хозяин отстал на две версии: вместе с объектом приходит, кто что поменял с тех пор.
  const conflict = sync.put(OWNER, code, { baseVersion: 1, workspace: home() });
  assert.equal(conflict.conflict, true);
  assert.deepEqual(conflict.log.map((e) => e.by.name), ['Анна']);
  // Вышла — имя у её правок остаётся; номеров установок нет.
  sync.leave(ANNA, code);
  const list = sync.people(OWNER, code);
  assert.equal(list.log[0].by.name, 'Анна');
  assert.ok(!JSON.stringify(list).includes(ANNA));
  // Журнал не растёт без конца, лишние ключи отбрасываются.
  for (let v = 3; v < 100; v += 1) sync.put(OWNER, code, { baseVersion: v, workspace: home({ stamps: { [`task:${v}`]: v * 100, '<script>': 1e9 + v } }) });
  assert.equal(sync.people(OWNER, code).log.length, 80);
  assert.ok(!JSON.stringify(sync.people(OWNER, code).log).includes('script'));
});

test('ссылка до пятницы: мастеру и подрядчику; срок виден в списке, продлить может хозяин', () => {
  fresh();
  const made = crew.create(OWNER, { object: HOME, master: 'm1', title: 'Квартира', name: 'Артём' });
  shares.create(OWNER, { title: 'Квартира', text: 'РАБОТЫ', to: 'contractor' }, { object: HOME });
  const all = () => links.list(OWNER, { object: HOME }).links;
  const master = all().find((l) => l.kind === 'crew'), paper = all().find((l) => l.kind === 'summary');
  assert.deepEqual([master.until, master.limits, paper.limits], [null, true, true]);
  // Мастеру — сколько угодно, сводка дольше своих 30 дней не живёт, и об этом сказано заранее.
  assert.deepEqual([master.last, Date.parse(paper.last) - Date.parse(paper.createdAt)], [null, 30 * DAY]);
  assert.equal(links.limit(OWNER, { key: paper.key, object: HOME, until: later(90 * DAY) }).until, paper.last);
  const friday = later(3 * DAY);
  assert.equal(links.limit(OWNER, { key: master.key, object: HOME, until: friday }).until, friday);
  links.limit(OWNER, { key: paper.key, object: HOME, until: friday });
  assert.throws(() => links.limit(STRANGER, { key: master.key, object: HOME, until: friday }), refused('not_owner'));
  assert.ok(all().every((l) => l.until === friday));
  assert.equal(crew.all(OWNER).links[0].closesAt, friday);
  after(4 * DAY, () => {
    assert.deepEqual(all(), []);
    assert.deepEqual(crew.all(OWNER).links, []);
    assert.equal(shares.page(paper.url.split('/').at(-1)), null);
    assert.equal(crew.sync(OWNER, { links: [{ id: made.link.id, after: 0 }] }).links[0].closed, true);
  });
  // Продлили — работает; сняли срок у сводки — вернулся общий, 30 дней.
  fresh();
  shares.create(OWNER, { title: 'Квартира', text: 'РАБОТЫ' }, { object: HOME });
  const one = links.list(OWNER, { object: HOME }).links[0], own = one.until;
  links.limit(OWNER, { key: one.key, object: HOME, until: friday });
  assert.equal(links.limit(OWNER, { key: one.key, object: HOME, until: null }).until, own);
});

test('сводка сразу с днём закрытия', () => {
  fresh();
  const until = later(2 * DAY), made = shares.create(OWNER, { title: 'Квартира', text: 'КОМНАТЫ', to: 'designer', until }, { object: HOME });
  assert.equal(made.until, until);
  assert.ok(shares.page(made.id));
  assert.equal(after(3 * DAY, () => shares.page(made.id)), null);
  assert.throws(() => shares.create(OWNER, { text: 'КОМНАТЫ', until: later(-DAY) }), refused('bad_day'));
});

const jpeg = (n) => Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(2000, n)]).toString('base64');
const room = (extra = {}) => ({ name: 'Гостиная', lines: [{ title: 'Краска стен', value: 'шалфей, матовая' }], photos: [{ id: 'aaaaaaaa-1', caption: 'Трубы <отопления>', wall: 'Стена А', date: '2026-04-18' }], ...extra });

test('наклейка: сначала описание, потом недостающие фото; адрес при обновлении прежний', () => {
  fresh();
  const first = passport.publish(OWNER, { title: 'Паспорт квартиры', rooms: [room()] }, { object: HOME, lang: 'ru' });
  assert.deepEqual(first.need, ['aaaaaaaa-1']);
  assert.ok(first.url.endsWith(`/n/${first.id}`));
  const withPhoto = room({ photos: [{ ...room().photos[0], image: jpeg(1) }], price: 100_000 });
  process.env.PASSPORT_OWNER_MB = '0.0001';
  assert.throws(() => passport.publish(OWNER, { id: first.id, title: 'Паспорт квартиры', rooms: [withPhoto] }, { object: HOME }), (e) => e.status === 429);
  delete process.env.PASSPORT_OWNER_MB;
  assert.deepEqual(passport.publish(OWNER, { id: first.id, title: 'Паспорт квартиры', rooms: [withPhoto] }, { object: HOME }).need, []);
  const page = passport.page(first.id, 'ru');
  assert.ok(page.includes('Трубы &lt;отопления&gt;') && page.includes('Стена А · снято 18 апреля 2026') && page.includes('шалфей, матовая') && page.includes('детектором'));
  assert.ok(!page.includes('100000') && !page.includes('сверлить можно'));
  assert.ok(passport.image(first.id, 'aaaaaaaa-1'));
  assert.equal(passport.image(first.id, '../passport'), null);
  for (const lang of ['en', 'es', 'zh']) assert.ok(passport.page(first.id, lang).length > 500);
  // Обновили без снимка — он остался; убрали из описания — стёрт.
  assert.deepEqual(passport.publish(OWNER, { id: first.id, rooms: [room()] }).need, []);
  passport.publish(OWNER, { id: first.id, rooms: [room({ photos: [] })] });
  assert.equal(passport.image(first.id, 'aaaaaaaa-1'), null);
  // Чужую не поменять, пустую не сделать.
  assert.throws(() => passport.publish(STRANGER, { id: first.id, rooms: [room()] }), refused('closed_link'));
  assert.throws(() => passport.publish(OWNER, { rooms: [{ name: 'Кухня' }] }), /пуст/);
  // Видна в «Кто видит объект», живёт годами, закрывается; удаление данных закрывает её тоже.
  const [mine] = links.list(OWNER, { object: HOME }).links;
  assert.equal(mine.kind, 'passport');
  assert.ok(after(5 * 365 * DAY, () => passport.page(first.id)), 'через пять лет открывается');
  links.close(OWNER, { key: mine.key, object: HOME });
  assert.equal(passport.page(first.id), null);
  assert.ok(links.isClosed('n', first.id));
  assert.ok(erase);
});
