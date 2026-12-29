// server/deploy/update.sh: синтаксис (bash -n), shellcheck (если установлен) и правка движков и сроков рендера в .env —
// прежние значения по умолчанию на нынешние, в свой порядок — Nano Banana 3 первым (владелец .env руками не правит).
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

// Ника: запасная модель и голоса.
const setenv = source.match(/^setenv\(\) .*\n/m)?.[0], nika = source.match(/^NIKA=[\s\S]*?^done\n/m)?.[0];
function runNika(env) {
  assert.ok(setenv && nika, 'в update.sh есть настройки Ники');
  const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'update-sh-')), '.env');
  fs.writeFileSync(file, env);
  const r = spawnSync('bash', ['-c', `set -uo pipefail\nENVF="$1"\n${setenv}${nika}`, 'update-sh', file], { encoding: 'utf8' });
  assert.equal(r.stderr, '');
  return { env: fs.readFileSync(file, 'utf8'), out: r.stdout };
}

test('Ника: к прежней одной модели добавляется запасная, свой список и пустые настройки — как были', () => {
  assert.equal(runNika('PORT=1\nOPENROUTER_ASSISTANT_MODELS="anthropic/claude-haiku-5.5"\r\n').env, 'PORT=1\nOPENROUTER_ASSISTANT_MODELS=anthropic/claude-haiku-5.5,deepseek/deepseek-v4.1-flash-1214\n');
  for (const env of ['PORT=1\nOPENROUTER_HELPER_MODELS=anthropic/claude-haiku-5.5\n', 'OPENROUTER_ASSISTANT_MODELS=google/gemini-4-flash\n', '# OPENROUTER_ASSISTANT_MODELS=anthropic/claude-haiku-5.5\n']) {
    assert.deepEqual(runNika(env), { env, out: '' });
  }
});

test('Ника: стандартные голоса ElevenLabs убираются, голос по ID и чужие модели остаются', () => {
  const r = runNika('OPENROUTER_TTS_VOICE_FEMALE=elevenlabs=jessica\nOPENROUTER_TTS_VOICE_MALE=google=Charon,elevenlabs/eleven-v3-conversational=eric,microsoft=ru-RU-Lev\n');
  assert.equal(r.env, 'OPENROUTER_TTS_VOICE_FEMALE=\nOPENROUTER_TTS_VOICE_MALE=google=Charon,microsoft=ru-RU-Lev\n');
  assert.match(r.out, /из OPENROUTER_TTS_VOICE_FEMALE убран стандартный голос ElevenLabs.*\(было: elevenlabs=jessica\)/);
  assert.equal(runNika(r.env).out, '', 'второй запуск ничего не меняет');
  const own = 'OPENROUTER_TTS_VOICE_FEMALE=elevenlabs=QtY3JBOUKEB5xzrRfOKc\n';
  assert.deepEqual(runNika(own), { env: own, out: '' });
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
  assert.ok(r.out.includes(`Откат движков и сроков (настройки — как до обновления): cp ${r.file}.bak-test ${r.file} && systemctl restart artstroy-ai`));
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

test('прежние значения по умолчанию — на нынешние (те же, что в коде и .env.example); своё остаётся', async () => {
  const old = 'google/gemini-3-pro-image,openai/gpt-image-2.6-sunburst';
  const example = fs.readFileSync(fileURLToPath(new URL('../.env.example', import.meta.url)), 'utf8');
  const now = (key) => example.match(new RegExp(`^(?:# )?${key}=(.*)$`, 'm'))[1];
  for (const nb3 of ['', `${NB3},`]) {
    const r = run(`OPENROUTER_IMAGE_MODELS=${nb3}${old},black-forest-labs/flux-3-image\r\nOPENROUTER_RENDER_CHOICES="${nb3}${old},bytedance-seed/seedream-5-0-pro"\nIMAGE_DEADLINE_MS=240000\nIMAGE_HEDGE_MS=95000\nIMAGE_HEDGE_MS_4K=125000\nIMAGE_COOLDOWN_MS=300000\n`);
    assert.equal(r.env, `OPENROUTER_IMAGE_MODELS=${now('OPENROUTER_IMAGE_MODELS')}\r\nOPENROUTER_RENDER_CHOICES="${now('OPENROUTER_RENDER_CHOICES')}"\nIMAGE_DEADLINE_MS=${now('IMAGE_DEADLINE_MS')}\nIMAGE_HEDGE_MS=${now('IMAGE_HEDGE_MS')}\nIMAGE_HEDGE_MS_4K=${now('IMAGE_HEDGE_MS_4K')}\nIMAGE_COOLDOWN_MS=${now('IMAGE_COOLDOWN_MS')}\n`);
  }
  const own = `OPENROUTER_IMAGE_MODELS=${NB3},openai/gpt-image-2.6-sunburst\nIMAGE_DEADLINE_MS=200000\nIMAGE_HEDGE_MS=9500\nIMAGE_COOLDOWN_MS=\n`;
  assert.equal(run(own).env, own);
  const { config } = await import('../src/config.js');
  if (process.env.OPENROUTER_IMAGE_MODELS || process.env.IMAGE_HEDGE_MS) return;
  assert.equal(config.openrouter.imageModels.join(), now('OPENROUTER_IMAGE_MODELS'));
  assert.equal(config.openrouter.photoImageModels.join(), now('OPENROUTER_PHOTO_IMAGE_MODELS'));
  assert.equal(config.openrouter.renderChoices.join(), now('OPENROUTER_RENDER_CHOICES'));
  const { deadlineMs, deadlineMs4K, hedgeMs, hedgeMs4K, slowMs, cooldownMs } = config.images;
  assert.deepEqual([deadlineMs, deadlineMs4K, hedgeMs, hedgeMs4K, slowMs, cooldownMs].map(String),
    ['DEADLINE_MS', 'DEADLINE_MS_4K', 'HEDGE_MS', 'HEDGE_MS_4K', 'SLOW_MS', 'COOLDOWN_MS'].map((key) => now(`IMAGE_${key}`)));
});
