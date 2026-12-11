import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'consent-'));
const consent = await import('../src/consent.js');
const A = '00000000-0000-4000-8000-0000000000a1', B = '00000000-0000-4000-8000-0000000000b2';

test('согласия считаются по дням, виду и версии, одна установка — один раз в день, без номеров установок', () => {
  consent.reset();
  const day = new Date('2026-12-11T10:00:00Z');
  consent.record(A, { kind: 'ai', version: 2, accepted: true }, day);
  consent.record(A, { kind: 'ai', version: 2, accepted: true }, day);
  consent.record(B, { version: 2, granted: false, at: '2026-12-11T10:00:00Z' }, day);
  consent.record(A, { kind: 'ai', version: 2, accepted: true }, new Date('2026-12-12T10:00:00Z'));
  assert.deepEqual(consent.stats(), { '2026-12-11': { 'ai:v2:yes': 1, 'ai:v2:no': 1 }, '2026-12-12': { 'ai:v2:yes': 1 } });
  // На диске — только счётчики по дням: ни номеров установок, ни хэшей ответов (соль дня — только в памяти).
  const saved = JSON.parse(fs.readFileSync(path.join(config.dataDir, 'consent.json'), 'utf8'));
  assert.deepEqual(Object.keys(saved), ['days']);
  assert.ok(!JSON.stringify(saved).includes(A) && !JSON.stringify(saved).includes(B));
  assert.throws(() => consent.record(A, { kind: 'AI!', accepted: true }), (e) => e.status === 400);
  assert.throws(() => consent.record(A, { kind: 'ai' }), (e) => e.status === 400);
});

test('согласия: хэши прежней версии в consent.json при следующей записи пропадают, счётчики остаются', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'consent-old-'));
  fs.writeFileSync(path.join(dir, 'consent.json'), JSON.stringify({ days: { '2026-12-10': { 'ai:v2:yes': 3 } }, seen: { day: '2026-12-10', ids: { abc: 1 } } }));
  const before = config.dataDir;
  config.dataDir = dir;
  try {
    consent.reset();
    // reset() в тестах очищает и счётчики — читаем файл заново, как после перезапуска сервера.
    const fresh = await import(`../src/consent.js?old=${Date.now()}`);
    fresh.record(A, { kind: 'ai', version: 2, accepted: true }, new Date('2026-12-11T10:00:00Z'));
    const saved = JSON.parse(fs.readFileSync(path.join(dir, 'consent.json'), 'utf8'));
    assert.deepEqual(saved, { days: { '2026-12-10': { 'ai:v2:yes': 3 }, '2026-12-11': { 'ai:v2:yes': 1 } } });
  } finally { config.dataDir = before; }
});
