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
  const saved = fs.readFileSync(path.join(config.dataDir, 'consent.json'), 'utf8');
  assert.ok(!saved.includes(A) && !saved.includes(B));
  assert.throws(() => consent.record(A, { kind: 'AI!', accepted: true }), (e) => e.status === 400);
  assert.throws(() => consent.record(A, { kind: 'ai' }), (e) => e.status === 400);
});
