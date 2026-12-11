import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const { config } = await import('../src/config.js');
const sw = await import('../src/ai-switch.js');
const { errorBody } = await import('../src/util.js');

test('аварийный выключатель: файл и переменная выключают функцию сразу, ответ 503 feature_disabled', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'aisw-'));
  const before = config.dataDir;
  config.dataDir = dir;
  delete process.env.AI_DISABLED;
  try {
    assert.equal(sw.off('imageEdit'), false);
    assert.doesNotThrow(() => sw.guard('POST', '/v1/ai/image-edit'));
    fs.writeFileSync(path.join(dir, 'ai-switch.json'), JSON.stringify({ disabled: ['imageEdit', 'smeta'] }));
    const later = Date.now() + 10_000;
    assert.deepEqual(sw.disabled(later).sort(), ['imageEdit', 'smeta']);
    assert.equal(sw.features().imageEdit, false);
    assert.equal(sw.features().chat, true);
    let caught;
    try { sw.guard('POST', '/v1/ai/image-edit'); } catch (error) { caught = error; }
    assert.equal(caught?.status, 503);
    const body = errorBody(caught);
    assert.equal(body.code, 'feature_disabled');
    assert.match(body.error, /временно выключена/);
    assert.equal(body.disabled, 'imageEdit');
    assert.throws(() => sw.guard('POST', '/v1/ai/smeta/0f8fad5b-d9cb-469f-a165-70867728950e/start'));
    // Чтение готовой сметы не трогаем.
    assert.doesNotThrow(() => sw.guard('GET', '/v1/ai/smeta/0f8fad5b-d9cb-469f-a165-70867728950e'));
    fs.writeFileSync(path.join(dir, 'ai-off.json'), JSON.stringify({ disabled: ['tts'] }));
    assert.equal(sw.off('tts'), false); // кеш файла — 3 с
    assert.ok(sw.disabled(Date.now() + 20_000).includes('tts'));
    process.env.AI_OFF = 'all';
    assert.throws(() => sw.guard('POST', '/v1/ai/chat'));
    assert.equal(sw.featureOf('POST', '/v1/ai/house/scans'), 'houseScan');
    assert.equal(sw.featureOf('POST', '/v1/cad/jobs'), 'cadExport');
  } finally {
    delete process.env.AI_DISABLED;
    delete process.env.AI_OFF;
    config.dataDir = before;
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
