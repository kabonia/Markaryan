// Команда видеокарте не может зависнуть навсегда: дольше срока — ssh завершается, команда падает с «timeout»,
// статус задания — «неизвестно» (опрос повторится), очередь видеокарты идёт дальше.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const bin = fs.mkdtempSync(path.join(os.tmpdir(), 'fake-ssh-'));
fs.writeFileSync(path.join(bin, 'ssh'), '#!/bin/sh\nsleep 30\n', { mode: 0o755 });
Object.assign(process.env, { PATH: `${bin}:${process.env.PATH}`, GPU_HOST: 'gpu@127.0.0.1', GPU_KEY: '/dev/null', NODE_ENV: 'test' });
const gpu = await import('../src/gpu.js');
test.after(() => fs.rmSync(bin, { recursive: true, force: true }));

test('зависшая команда — «timeout» в срок', async () => {
  const started = Date.now();
  await assert.rejects(gpu.ssh('run abc', { timeoutMs: 300 }), /gpu run: timeout/);
  assert.ok(Date.now() - started < 2_000, `${Date.now() - started} мс`);
});

test('сроки по умолчанию: файлы — 10 минут, команды — 2', () => {
  assert.equal(gpu.sshTimeoutMs({ input: 'a.jpg' }), 600_000);
  assert.equal(gpu.sshTimeoutMs({ output: 'b.mp4' }), 600_000);
  assert.equal(gpu.sshTimeoutMs({}), 120_000);
});
