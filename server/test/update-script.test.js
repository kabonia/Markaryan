// server/deploy/update.sh: синтаксис (bash -n), shellcheck (если установлен) и правка порядка движков рендера в .env —
// Nano Banana 3 первым, только если порядок задан в настройках и его там нет (владелец .env руками не правит).
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const SCRIPT = fileURLToPath(new URL('../deploy/update.sh', import.meta.url));
const source = fs.readFileSync(SCRIPT, 'utf8');
const NB3 = 'google/gemini-nano-banana-3';

test('update.sh: синтаксис bash', () => {
  const r = spawnSync('bash', ['-n', SCRIPT], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
});

test('update.sh: shellcheck без предупреждений', (t) => {
  const has = spawnSync('shellcheck', ['--version']);
  if (has.error || has.status !== 0) { t.skip('shellcheck не установлен'); return; }
  const r = spawnSync('shellcheck', ['-S', 'warning', SCRIPT], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stdout + r.stderr);
});

// Правка — кусок самого скрипта (весь скрипт запускать нельзя: он ищет сервер и перезапускает его).
const block = source.match(/^NB3=[\s\S]*?^\[ "\$NB3_CHANGED" = 1 \][^\n]*\n/m)?.[0];

function run(env) {
  assert.ok(block, 'the engine-order block is in update.sh');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'update-sh-'));
  const file = path.join(dir, '.env');
  fs.writeFileSync(file, env);
  const script = `set -uo pipefail\nENVF="$1"\nTS=test\nRESTART='systemctl restart artstroy-ai'\n${block}echo "changed=$NB3_CHANGED"\n`;
  const r = spawnSync('bash', ['-c', script, 'update-sh', file], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  return { env: fs.readFileSync(file, 'utf8'), out: r.stdout, file };
}

test('нет ключей порядка — настройки не трогаются', () => {
  const env = 'OPENROUTER_API_KEY=sk-or-test\nPORT=8080\n';
  const r = run(env);
  assert.equal(r.env, env);
  assert.equal(r.out, 'changed=0\n');
});

test('порядок задан без Nano Banana 3 — он первым, напечатано «было» и откат', () => {
  const r = run('PORT=8080\nOPENROUTER_IMAGE_MODELS=google/gemini-3-pro-image,openai/gpt-image-2.6-sunburst\nX=1\n');
  assert.equal(r.env, `PORT=8080\nOPENROUTER_IMAGE_MODELS=${NB3},google/gemini-3-pro-image,openai/gpt-image-2.6-sunburst\nX=1\n`);
  assert.match(r.out, /OPENROUTER_IMAGE_MODELS — Nano Banana 3 первым \(было: google\/gemini-3-pro-image,openai\/gpt-image-2\.6-sunburst\)/);
  assert.ok(r.out.includes(`Откат порядка движков (настройки — как до обновления): cp ${r.file}.bak-test ${r.file} && systemctl restart artstroy-ai`));
  assert.match(r.out, /changed=1\n$/);
});

test('кавычки сохраняются', () => {
  const r = run('OPENROUTER_RENDER_CHOICES="google/gemini-3-pro-image,bytedance-seed/seedream-5-0-pro"\nOPENROUTER_IMAGE_MODELS=\'google/gemini-3-pro-image\'\n');
  assert.equal(r.env, `OPENROUTER_RENDER_CHOICES="${NB3},google/gemini-3-pro-image,bytedance-seed/seedream-5-0-pro"\nOPENROUTER_IMAGE_MODELS='${NB3},google/gemini-3-pro-image'\n`);
});

test('Nano Banana 3 уже есть (не первым) или значение пустое — не трогаем', () => {
  const env = `OPENROUTER_IMAGE_MODELS=google/gemini-3-pro-image, ${NB3}\nOPENROUTER_RENDER_CHOICES=\n`;
  assert.equal(run(env).env, env);
  const quotedEmpty = 'OPENROUTER_IMAGE_MODELS=""\n';
  assert.equal(run(quotedEmpty).env, quotedEmpty);
});

test('повторы ключа — меняется последняя строка (она действует); закомментированная — нет', () => {
  const r = run('# OPENROUTER_IMAGE_MODELS=google/gemini-3-pro-image\nOPENROUTER_IMAGE_MODELS=black-forest-labs/flux-3-image\nOPENROUTER_IMAGE_MODELS=google/gemini-3-pro-image\n');
  assert.equal(r.env, `# OPENROUTER_IMAGE_MODELS=google/gemini-3-pro-image\nOPENROUTER_IMAGE_MODELS=black-forest-labs/flux-3-image\nOPENROUTER_IMAGE_MODELS=${NB3},google/gemini-3-pro-image\n`);
});

test('строки Windows (CRLF) и повторный запуск', () => {
  const first = run('OPENROUTER_IMAGE_MODELS=google/gemini-3-pro-image\r\nPORT=8080\r\n');
  assert.equal(first.env, `OPENROUTER_IMAGE_MODELS=${NB3},google/gemini-3-pro-image\r\nPORT=8080\r\n`);
  assert.match(first.out, /\(было: google\/gemini-3-pro-image\)\n/);
  const again = run(first.env);
  assert.equal(again.env, first.env, 'a second run changes nothing');
  assert.equal(again.out, 'changed=0\n');
});
