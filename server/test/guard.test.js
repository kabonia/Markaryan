import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'guard-'));
const guard = await import('../src/guard.js');
const req = (remoteAddress, forwarded) => ({ socket: { remoteAddress }, headers: forwarded ? { 'x-forwarded-for': forwarded } : {} });

test('адрес человека: последний, который дописал свой прокси; чужому заголовку без прокси не верим', () => {
  assert.equal(guard.clientIP(req('127.0.0.1', '5.6.7.8')), '5.6.7.8');
  assert.equal(guard.clientIP(req('127.0.0.1', '1.1.1.1, 5.6.7.8')), '5.6.7.8');
  assert.equal(guard.clientIP(req('::ffff:172.18.0.5', '9.9.9.9, 5.6.7.8, 10.0.0.2')), '5.6.7.8', 'свои прокси в цепочке пропускаются');
  assert.equal(guard.clientIP(req('8.8.4.4', '1.1.1.1')), '8.8.4.4', 'пришли напрямую — заголовок ни при чём');
  assert.equal(guard.clientIP(req('127.0.0.1')), '127.0.0.1');
  assert.equal(guard.clientIP(req('127.0.0.1', 'мусор, 5.6.7.8:443')), '5.6.7.8');
  assert.equal(guard.clientIP(req('127.0.0.1', '10.0.0.7')), '10.0.0.7');
  assert.equal(guard.clientIP({ socket: {}, headers: {} }), '');
  process.env.PROXY_HOPS = '1';
  try { assert.equal(guard.clientIP(req('127.0.0.1', '5.6.7.8, 99.99.99.99')), '5.6.7.8'); } finally { delete process.env.PROXY_HOPS; }
});

test('IPv6: один дом — один адрес, сколько бы раз он ни сменился внутри своей сети', () => {
  const a = guard.clientIP(req('127.0.0.1', '2a00:1fa0:4b2:7c10:1:2:3:4')), b = guard.clientIP(req('::1', '2A00:1FA0:04b2:7c10::99'));
  assert.equal(a, '2a00:1fa0:4b2:7c10::/64');
  assert.equal(b, a);
  assert.notEqual(guard.clientIP(req('::1', '2a00:1fa0:4b2:7c11::1')), a);
  assert.equal(guard.clientIP(req('::1', '2001:db8::1')), '2001:db8:0:0::/64');
});

test('отпечаток: одинаков у одного значения, свой у каждого вида, переживает перезапуск; сам адрес не виден', async () => {
  const one = guard.fingerprint('ip', '5.6.7.8');
  assert.match(one, /^[0-9a-f]{24}$/);
  assert.equal(guard.fingerprint('ip', '5.6.7.8'), one);
  assert.notEqual(guard.fingerprint('person', '5.6.7.8'), one);
  assert.equal(fs.statSync(path.join(config.dataDir, 'ids-secret')).mode & 0o777, 0o600);
  const again = await import('../src/guard.js?again');
  assert.equal(again.fingerprint('ip', '5.6.7.8'), one);
});

test('предел за период: считает по ключу, старое забывает, память не растёт', () => {
  const limit = guard.limiter({ max: 2, ms: 1000 });
  assert.ok(limit.take('a', 0) && limit.take('a', 10));
  assert.equal(limit.take('a', 20), false);
  assert.ok(limit.take('b', 20));
  assert.ok(limit.take('a', 1005), 'первое событие вышло из окна');
  assert.equal(limit.full('a', 1006), true);
  limit.sweep(5000);
  assert.equal(limit.size(), 0);
  let max = 1;
  const live = guard.limiter({ max: () => max, ms: 1000 });
  live.add('x', 0);
  assert.ok(live.full('x', 1)); max = 5; assert.ok(!live.full('x', 1));
});

test('место на диске: загрузка не занимает последние мегабайты, без места — «попробуйте позже»', () => {
  guard.needRoom(1);
  assert.throws(() => guard.needRoom(Number.MAX_SAFE_INTEGER), (e) => e.status === 503);
  process.env.DISK_MIN_FREE_MB = '1000000000';
  try { assert.throws(() => guard.needRoom(1), (e) => e.status === 503 && e.retryable && e.code === 'busy'); } finally { delete process.env.DISK_MIN_FREE_MB; }
});

test('память под тела запросов: общий предел и четверть на адрес, после ответа освобождается', () => {
  process.env.BODIES_MAX_MB = '4';
  const mb = 1024 * 1024;
  try {
    const one = guard.bodyMemory('1.1.1.1');
    one.add(mb);
    assert.throws(() => one.add(1), (e) => e.status === 503 && e.retryable, 'четверть на адрес');
    const others = ['2.2.2.2', '3.3.3.3', '4.4.4.4'].map((ip) => { const m = guard.bodyMemory(ip); m.add(mb); return m; });
    assert.throws(() => guard.bodyMemory('5.5.5.5').add(1), (e) => e.status === 503, 'общий предел');
    one.release(); one.release();
    guard.bodyMemory('5.5.5.5').add(1);
    for (const m of others) m.release();
    assert.equal(guard.bodiesHeld(), 1);
  } finally { delete process.env.BODIES_MAX_MB; }
});

test('текст: смайлик не режется пополам, невидимые знаки убраны, ответ читается целиком', () => {
  assert.equal(guard.cut('аб😀', 3), 'аб');
  assert.equal(guard.cut('аб😀', 4), 'аб😀');
  assert.equal(guard.cleanText('  Иван\u202e\u0007 ', 20), 'Иван');
  assert.equal(guard.cleanText(null, 5), '');
  assert.equal(guard.cleanLines('Раз\r\nдва\n\n\n\nтри', 100), 'Раз\nдва\n\nтри');
  const half = 'x\ud83d', literal = '\\ud83d';
  const text = guard.jsonText({ half, literal, whole: '😀', nested: [`${half}"`] });
  assert.ok(!/(?<!\\)(?:\\\\)*\\ud[89ab]/.test(text));
  assert.deepEqual(JSON.parse(text), { half: 'x\ufffd', literal, whole: '😀', nested: ['x\ufffd"'] });
  assert.equal(guard.jsonText({ a: 1 }), '{"a":1}');
});
