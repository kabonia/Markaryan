// «Кто видит объект»: участники с именами и временем входа, закрытие доступа одному и всем, смена кода; запись — только
// своего объекта; старые записи и старые приложения работают как раньше. Номера установок наружу не уходят.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const { config } = await import('../src/config.js');
const dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'people-'));
config.dataDir = dataDir;
test.after(() => fs.rmSync(dataDir, { recursive: true, force: true }));
const sync = await import('../src/object-sync.js');

const id = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const OWNER = id(1), ANNA = id(2), IVAN = id(3), STRANGER = id(4);
const HOME = 'AAAAAAAA-0000-4000-8000-00000000000A';
const home = (extra = {}) => ({ id: HOME, passport: { name: 'Квартира на Лесной' }, budget: 1_200_000, ...extra });
const refused = (code, status) => (error) => error.code === code && (!status || error.status === status);
/** Чистая папка: каждый тест — со своими объектами. */
const fresh = () => { config.dataDir = fs.mkdtempSync(path.join(dataDir, 'case-')); };
const noInstalls = (answer) => { for (const install of [OWNER, ANNA, IVAN, STRANGER]) assert.ok(!JSON.stringify(answer).includes(install), 'номер установки наружу не уходит'); };

test('кто видит: хозяин первым, имена и время входа, короткие метки вместо номеров установок', () => {
  fresh();
  const { code } = sync.share(OWNER, { workspace: home(), name: '  Олег  ' });
  const joined = sync.get(ANNA, code);
  assert.deepEqual([joined.members, joined.owner, joined.version, joined.workspace.id], [2, false, 1, HOME]);
  const list = sync.rename(ANNA, code, { name: 'Анна\n\u200b Петрова' });
  assert.deepEqual(list.people.map((p) => [p.name, p.owner, p.me]), [['Олег', true, false], ['Анна Петрова', false, true]]);
  assert.ok(list.people.every((p) => /^[A-Za-z0-9_-]{8}$/.test(p.id) && Date.parse(p.joinedAt) && Date.parse(p.seenAt)));
  assert.equal(list.owner, false);
  assert.equal(sync.people(OWNER, code).owner, true);
  // Метки не меняются от запроса к запросу: по ним хозяин закрывает доступ.
  assert.deepEqual(sync.people(OWNER, code).people.map((p) => p.id), list.people.map((p) => p.id));
  noInstalls([joined, list, sync.people(OWNER, code)]);
  // Имя по желанию: убрать можно, длинное — до 40 знаков, эмодзи не режется пополам.
  assert.equal(sync.rename(ANNA, code, { name: '' }).people[1].name, '');
  assert.equal(Array.from(sync.rename(ANNA, code, { name: '👷'.repeat(60) }).people[1].name).length, 40);
  // Имя можно прислать и вместе с правкой.
  sync.put(ANNA, code, { baseVersion: 1, workspace: home(), name: 'Аня' });
  assert.equal(sync.people(OWNER, code).people[1].name, 'Аня');
  // Чужому список не показывают, «посмотреть» участником не делает.
  assert.throws(() => sync.people(STRANGER, code), refused('not_member', 403));
  assert.equal(sync.people(OWNER, code).people.length, 2);
});

test('копия из аккаунта со всей командой: хозяину целиком, вошедшему по коду — только отмеченные люди', () => {
  fresh();
  const team = [{ id: 'a', name: 'Пётр', phone: '+79001112233', note: 'звонить утром', shared: false }, { id: 'b', name: 'Олег', phone: '+79004445566', note: 'свой', shared: true }];
  const tasks = [{ id: 't', title: 'Стяжка', assignee: 'Пётр', assigneePhone: '+79001112233' }, { id: 'u', title: 'Плитка', assignee: 'Олег' }];
  const { code } = sync.share(OWNER, { workspace: home({ copyKind: 'account', team, tasks }) });
  assert.deepEqual(sync.get(OWNER, code).workspace.team, team);
  for (const seen of [sync.get(ANNA, code).workspace, sync.put(ANNA, code, { baseVersion: 0, workspace: home() }).workspace]) {
    assert.deepEqual(seen.team, [{ id: 'b', name: 'Олег', phone: '+79004445566', shared: true }]);
    assert.deepEqual(seen.tasks.map((t) => t.assignee), ['', 'Олег']);
    assert.ok(!JSON.stringify(seen).includes('1112233') && seen.copyKind === 'code');
  }
});

test('хозяин закрыл доступ: участник не читает, не пишет и по старому коду не вернётся; остальные работают дальше', () => {
  fresh();
  const { code } = sync.share(OWNER, { workspace: home() });
  sync.get(ANNA, code); sync.get(IVAN, code);
  sync.rename(IVAN, code, { name: 'Иван' });
  const ivan = sync.people(OWNER, code).people.find((p) => p.name === 'Иван').id;
  assert.throws(() => sync.remove(ANNA, code, { person: ivan }), refused('not_owner', 403));
  const after = sync.remove(OWNER, code, { person: ivan });
  assert.equal(after.people.length, 2);
  assert.notEqual(after.code, code, 'код сменился сам');
  // Ни чтения, ни записи, ни объекта в ответе о конфликте.
  for (const attempt of [() => sync.get(IVAN, code), () => sync.people(IVAN, code), () => sync.rename(IVAN, code, { name: 'я' }),
    () => sync.put(IVAN, code, { baseVersion: 1, workspace: home() }), () => sync.put(IVAN, code, { baseVersion: 0, workspace: home() }),
    () => sync.put(IVAN, after.code, { baseVersion: 1, workspace: home() })]) assert.throws(attempt, refused('removed', 403));
  // Переставил приложение (новая установка) или переслал код другу — старый код не пускает никого нового.
  assert.throws(() => sync.get(STRANGER, code), refused('code_changed', 403));
  // Анна работает и по прежнему коду (старое приложение), и узнаёт новый.
  const put = sync.put(ANNA, code, { baseVersion: 1, workspace: home({ budget: 5 }) });
  assert.deepEqual([put.version, put.code], [2, after.code]);
  assert.equal(sync.get(ANNA, code).code, after.code);
  // Повтор того же запроса (ответ потерялся в дороге) ничего больше не меняет.
  assert.equal(sync.remove(OWNER, code, { person: ivan }).code, after.code);
  // Метка из чужого или старого списка — отказ, а не «закрыто».
  assert.throws(() => sync.remove(OWNER, after.code, { person: 'nobody12' }), refused('no_person', 404));
  assert.throws(() => sync.remove(OWNER, after.code, { person: after.people.find((p) => p.me).id }), (e) => e.status === 400);
  // Передумал: новый код снова впускает.
  assert.equal(sync.get(IVAN, after.code).members, 3);
  assert.equal(sync.put(IVAN, after.code, { baseVersion: 2, workspace: home() }).version, 3);
});

test('сменить код: участники остаются, новых пускает только новый; повтор второй раз код не меняет', () => {
  fresh();
  const first = sync.share(OWNER, { workspace: home() }).code;
  sync.get(ANNA, first);
  assert.throws(() => sync.renew(ANNA, first), refused('not_owner'));
  const second = sync.renew(OWNER, first).code;
  assert.notEqual(second, first);
  assert.equal(sync.renew(OWNER, first).code, second, 'пришёл прежний код — смена уже сделана');
  const third = sync.renew(OWNER, second).code;
  assert.throws(() => sync.get(STRANGER, first), refused('code_changed'));
  assert.throws(() => sync.get(STRANGER, second), refused('code_changed'));
  for (const code of [first, second, third]) assert.equal(sync.get(ANNA, code).code, third);
  assert.equal(sync.get(STRANGER, third).members, 3);
  // «Пригласить» ещё раз — тот же новый код, а не ещё один общий объект.
  assert.equal(sync.share(OWNER, { workspace: home() }).code, third);
  // Прежних кодов помним 50: дольше — участник спросит новый.
  let code = third;
  for (let i = 0; i < 50; i += 1) code = sync.renew(OWNER, code).code;
  assert.throws(() => sync.get(ANNA, first), refused('not_found', 404));
  assert.equal(sync.get(ANNA, third).code, code);
});

test('записать можно только сам этот объект', () => {
  fresh();
  const { code } = sync.share(OWNER, { workspace: home() });
  sync.get(ANNA, code);
  assert.throws(() => sync.put(ANNA, code, { baseVersion: 1, workspace: { id: id(77), budget: 0 } }), refused('other_object', 409));
  assert.equal(sync.get(OWNER, code).workspace.budget, 1_200_000);
  // Тот же номер строчными — тот же объект.
  assert.equal(sync.put(ANNA, code, { baseVersion: 1, workspace: { ...home(), id: HOME.toLowerCase() } }).version, 2);
});

test('закрыть всем: остальные видят «хозяин закрыл доступ», данных на сервере не остаётся; участник выходит сам', () => {
  fresh();
  const { code } = sync.share(OWNER, { workspace: home() });
  sync.get(ANNA, code); sync.get(IVAN, code);
  assert.deepEqual(sync.leave(IVAN, code), { ok: true });
  assert.deepEqual(sync.leave(IVAN, code), { ok: true }, 'повтор выхода — не ошибка');
  assert.throws(() => sync.put(IVAN, code, { baseVersion: 1, workspace: home() }), refused('not_member', 403));
  assert.equal(sync.get(IVAN, code).members, 3, 'вышел сам — по тому же коду вернётся');
  const next = sync.renew(OWNER, code).code;
  assert.equal(sync.leave(OWNER, code).deleted, true);
  for (const old of [code, next]) {
    assert.throws(() => sync.get(ANNA, old), refused('closed', 410));
    assert.throws(() => sync.put(ANNA, old, { baseVersion: 1, workspace: home() }), refused('closed', 410));
  }
  assert.throws(() => sync.get(ANNA, 'ABCDEFGH'), refused('not_found', 404));
  const left = fs.readdirSync(path.join(config.dataDir, 'objects')).map((f) => fs.readFileSync(path.join(config.dataDir, 'objects', f), 'utf8')).join('');
  assert.ok(!left.includes('Лесной') && !left.includes(OWNER) && !left.includes(ANNA), 'ни объекта, ни участников');
  assert.notEqual(sync.share(OWNER, { workspace: home() }).code, next);
});

test('записи прежнего сервера: участники без имён, метки постоянны, старое приложение работает без изменений', () => {
  fresh();
  const folder = path.join(config.dataDir, 'objects');
  fs.mkdirSync(folder, { recursive: true });
  const at = '2026-12-01T10:00:00.000Z';
  fs.writeFileSync(path.join(folder, 'ABCDEFGH.json'), JSON.stringify({ code: 'ABCDEFGH', version: 7, workspace: home(), owner: OWNER, members: [OWNER, ANNA, IVAN], updatedAt: at, updatedBy: ANNA }));
  fs.writeFileSync(path.join(folder, 'index.json'), JSON.stringify({ [`${OWNER}:${HOME}`]: 'ABCDEFGH' }));
  const list = sync.people(OWNER, 'ABCDEFGH');
  assert.deepEqual(list.people.map((p) => [p.owner, p.name, p.joinedAt]), [[true, '', null], [false, '', null], [false, '', null]]);
  assert.equal(list.people[1].seenAt, at, 'кто менял последним — тогда и был');
  assert.equal(list.people[2].seenAt, null);
  assert.deepEqual(sync.people(OWNER, 'ABCDEFGH').people.map((p) => p.id), list.people.map((p) => p.id));
  // Прежнее приложение: открыть, отправить правку, конфликт, выйти — те же поля.
  const got = sync.get(ANNA, 'ABCDEFGH');
  for (const key of ['code', 'version', 'workspace', 'updatedAt', 'members', 'owner']) assert.ok(key in got, key);
  assert.equal(sync.put(ANNA, 'ABCDEFGH', { baseVersion: 7, workspace: home({ budget: 5 }) }).version, 8);
  const conflict = sync.put(OWNER, 'ABCDEFGH', { baseVersion: 7, workspace: home() });
  assert.deepEqual([conflict.conflict, conflict.version, conflict.workspace.id], [true, 8, HOME]);
  assert.deepEqual(sync.leave(ANNA, 'ABCDEFGH'), { ok: true });
  assert.equal(sync.people(OWNER, 'ABCDEFGH').people.length, 2);
});

test('прислали то же самое — версия прежняя; у кого она свежая, получает ответ без самого объекта', () => {
  fresh();
  const same = home({ stamps: { 'task:1': 10 } });
  const { code } = sync.share(OWNER, { workspace: same, name: 'Олег' });
  sync.get(ANNA, code);
  assert.equal(sync.put(ANNA, code, { baseVersion: 1, workspace: same, name: 'Анна' }).version, 1);
  assert.equal(sync.people(OWNER, code).people[1].name, 'Анна', 'имя принято и без правок');
  const short = sync.get(OWNER, code, '1');
  assert.deepEqual([short.version, short.members, 'workspace' in short, 'log' in short], [1, 2, false, false]);
  sync.put(ANNA, code, { baseVersion: 1, workspace: home({ stamps: { 'task:1': 12 } }) });
  const fresher = sync.get(OWNER, code, '1');
  assert.deepEqual([fresher.version, fresher.workspace.stamps['task:1'], fresher.log.map((e) => e.what)], [2, 12, [['task:1']]]);
  // Прежнее приложение версию не присылает: объект приходит всегда.
  assert.equal(sync.get(OWNER, code).workspace.id, HOME);
});

test('уборка: прежний код живёт, пока жив объект; год без входа — уходит и объект, и его коды', () => {
  fresh();
  const first = sync.share(OWNER, { workspace: home() }).code;
  sync.get(ANNA, first);
  const second = sync.renew(OWNER, first).code;
  const folder = path.join(config.dataDir, 'objects');
  const object = path.join(folder, `${second}.json`), note = path.join(folder, `${first}.note`);
  const long = new Date(Date.now() - 400 * 86_400_000);
  fs.utimesSync(note, long, long);
  assert.equal(sync.cleanup(), 0);
  assert.equal(sync.get(ANNA, first).code, second);
  fs.utimesSync(object, long, long);
  assert.equal(sync.cleanup(), 1);
  sync.cleanup();
  assert.ok(!fs.existsSync(object) && !fs.existsSync(note));
  // «Хозяин закрыл доступ» тоже видно год.
  const closed = sync.share(OWNER, { workspace: home() }).code;
  sync.leave(OWNER, closed);
  assert.equal(sync.cleanup(), 0);
  assert.throws(() => sync.get(ANNA, closed), refused('closed', 410));
  assert.equal(sync.cleanup(Date.now() + 366 * 86_400_000), 1);
  assert.throws(() => sync.get(ANNA, closed), refused('not_found', 404));
});

test('откат на прежнюю версию: в файлах кодов — только целые объекты, отметки лежат отдельно', () => {
  fresh();
  const first = sync.share(OWNER, { workspace: home() }).code;
  sync.get(ANNA, first);
  const second = sync.renew(OWNER, first).code;
  const closed = sync.share(ANNA, { workspace: { id: id(55) } }).code;
  sync.leave(ANNA, closed);
  // Прежняя версия читает `<код>.json` и ждёт в нём участников, хозяина, номер версии и сам объект; нет файла — «кода нет».
  const folder = path.join(config.dataDir, 'objects');
  const codes = fs.readdirSync(folder).filter((name) => /^[A-Z0-9]{8}\.json$/.test(name));
  assert.deepEqual(codes, [`${second}.json`]);
  const entry = JSON.parse(fs.readFileSync(path.join(folder, codes[0]), 'utf8'));
  assert.deepEqual([entry.code, entry.version, entry.owner, entry.members, entry.workspace.id], [second, 1, OWNER, [OWNER, ANNA], HOME]);
  assert.deepEqual(Object.values(JSON.parse(fs.readFileSync(path.join(folder, 'index.json'), 'utf8'))), [second, second]);
  // Вернулись на новую — отметки снова в силе.
  assert.equal(sync.get(ANNA, first).code, second);
  assert.throws(() => sync.get(OWNER, closed), refused('closed', 410));
});

test('предел — 10 человек; закрыли доступ одному — место освободилось', () => {
  fresh();
  let { code } = sync.share(OWNER, { workspace: home() });
  for (let n = 10; n < 19; n += 1) sync.get(id(n), code);
  assert.throws(() => sync.get(STRANGER, code), refused('full', 403));
  code = sync.remove(OWNER, code, { person: sync.people(OWNER, code).people[1].id }).code;
  assert.equal(sync.get(STRANGER, code).members, 10);
});

test('аккаунт удалён: свои объекты закрыты, из чужих вышел', () => {
  fresh();
  const mine = sync.share(OWNER, { workspace: home() }).code;
  const other = sync.share(ANNA, { workspace: { id: id(55) } }).code;
  sync.get(OWNER, other);
  sync.get(IVAN, mine);
  assert.deepEqual(sync.leaveAll(OWNER), { closed: 1, left: 1 });
  assert.throws(() => sync.get(IVAN, mine), refused('closed'));
  assert.equal(sync.people(ANNA, other).people.length, 1);
  for (const name of fs.readdirSync(path.join(config.dataDir, 'objects'))) assert.ok(!fs.readFileSync(path.join(config.dataDir, 'objects', name), 'utf8').includes(OWNER), `номера установки не осталось: ${name}`);
  assert.deepEqual(sync.leaveAll(OWNER), { closed: 0, left: 0 });
  // Кто вошёл до указателя, в нём не записан: коды называет само приложение. Чужой и несуществующий код ничего не меняют.
  const old = { code: 'ABCDEFGH', version: 3, workspace: { id: id(77) }, owner: ANNA, members: [ANNA, OWNER], updatedAt: '2026-10-01T00:00:00.000Z', updatedBy: OWNER };
  fs.writeFileSync(path.join(config.dataDir, 'objects', 'ABCDEFGH.json'), JSON.stringify(old));
  assert.deepEqual(sync.leaveAll(OWNER), { closed: 0, left: 0 });
  assert.deepEqual(sync.leaveAll(OWNER, ['ABCDEFGH', 'ZZZZZZZZ', '../../x', 5, null]), { closed: 0, left: 1 });
  assert.ok(!fs.readFileSync(path.join(config.dataDir, 'objects', 'ABCDEFGH.json'), 'utf8').includes(OWNER));
  assert.equal(sync.people(ANNA, 'ABCDEFGH').people.length, 1);
  assert.deepEqual(sync.leaveAll(STRANGER, ['ABCDEFGH']), { closed: 0, left: 0 });
  assert.equal(sync.people(ANNA, 'ABCDEFGH').people.length, 1);
});
