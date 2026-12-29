// Picture engines through the server, against fake OpenRouter, OpenAI, Black Forest Labs and Yandex APIs.
import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { spawn } from 'node:child_process';
import { freePort } from './with-server.js';

const FAKE = await freePort(), PORT = await freePort(), PORT_YANDEX = await freePort();
const headers = { 'X-Install-ID': 'a1b2c3d4e5f60718293a', 'Content-Type': 'application/json' };
const seen = [];
const PNG = Buffer.from('fake-image').toString('base64');
const reference = 'R'.repeat(2000);

function fakeAPIs() {
  return http.createServer(async (req, res) => {
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    const raw = Buffer.concat(chunks).toString('utf8');
    let body = {};
    try { body = raw ? JSON.parse(raw) : {}; } catch { body = { multipart: raw }; }
    seen.push({ url: req.url, headers: req.headers, body });
    const json = (status, value) => { res.writeHead(status, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(value)); };

    if (req.url === '/or/images') {
      if (body.model === 'google/broken-image') return json(502, { error: { code: 502, message: 'upstream down' } });
      return json(200, { created: 1, data: [{ b64_json: PNG, media_type: 'image/png' }] });
    }
    if (req.url === '/oa/images/edits' || req.url === '/oa/images/generations') return json(200, { data: [{ b64_json: PNG }] });
    if (req.url === '/bfl/flux-3-image') return json(200, { id: 'task-1', polling_url: `http://127.0.0.1:${FAKE}/bfl/get_result?id=task-1` });
    if (req.url.startsWith('/bfl/get_result')) {
      const polls = seen.filter((s) => s.url.startsWith('/bfl/get_result')).length;
      return json(200, polls < 2 ? { status: 'Pending' } : { status: 'Ready', result: { sample: `http://127.0.0.1:${FAKE}/bfl/sample.jpg` } });
    }
    if (req.url === '/bfl/sample.jpg') { res.end(Buffer.from('fake-image')); return; }
    if (req.url === '/ya/images/generations') return json(200, { data: [{ b64_json: PNG }] });
    return json(404, {});
  }).listen(FAKE);
}

function startServer(port, env) {
  const child = spawn(process.execPath, ['src/index.js'], {
    env: { ...process.env, PORT: String(port), DATA_DIR: `./data-test-images-${port}`, GIGACHAT_AUTH_KEY: '', OPENROUTER_API_KEY: '', OPENAI_API_KEY: '', BFL_API_KEY: '', YANDEX_API_KEY: '', ...env },
    stdio: 'pipe',
  });
  return { child, ready: new Promise((resolve) => child.stdout.once('data', resolve)) };
}

test('picture engines through the server', async (t) => {
  const fake = fakeAPIs();
  const server = startServer(PORT, {
    OPENROUTER_API_KEY: 'sk-or-test', OPENROUTER_BASE: `http://127.0.0.1:${FAKE}/or`,
    OPENROUTER_IMAGE_MODELS: 'google/broken-image,google/gemini-3-pro-image,black-forest-labs/flux-3-image',
    OPENROUTER_PHOTO_IMAGE_MODELS: 'google/broken-image,google/gemini-3-pro-image',
    OPENAI_API_KEY: 'sk-test', OPENAI_BASE: `http://127.0.0.1:${FAKE}/oa`,
    BFL_API_KEY: 'bfl-test', BFL_BASE: `http://127.0.0.1:${FAKE}/bfl`, BFL_POLL_MS: '20',
    IMAGE_ENGINES: 'openrouter,openai,bfl', IMAGE_RESOLUTION: '2k', IMAGE_COOLDOWN_MS: '0',
  });
  t.after(() => { server.child.kill('SIGKILL'); fake.close(); });
  await server.ready;
  const base = `http://127.0.0.1:${PORT}`;
  const post = (path, body) => fetch(`${base}${path}`, { method: 'POST', headers, body: JSON.stringify(body) });

  // Engines in the configured order; old apps still see "flux" and "gpt".
  const caps = await (await fetch(`${base}/v1/ai/capabilities`, { headers })).json();
  assert.deepEqual(caps.imageEngines.map((e) => e.id), [
    'openrouter:google/broken-image', 'openrouter:google/gemini-3-pro-image', 'openrouter:black-forest-labs/flux-3-image',
    'openai:gpt-image-2.6-sunburst', 'bfl:flux-3-image',
  ]);
  assert.equal(caps.imageEngines[1].title, 'Nano Banana Pro');
  assert.deepEqual(caps.imageEdit, ['flux', 'gpt']);
  assert.equal(caps.imageGenerate, true);

  // "auto": the first engine fails, the next one answers; the reference goes as a data URL.
  let r = await (await post('/v1/ai/image-edit', { image: reference, prompt: 'фотореализм', engine: 'auto', aspectRatio: '4:3' })).json();
  assert.equal(r.image, PNG);
  assert.equal(r.engine, 'openrouter:google/gemini-3-pro-image');
  assert.equal(r.title, 'Nano Banana Pro');
  const orCall = seen.filter((s) => s.url === '/or/images').at(-1);
  assert.equal(orCall.headers.authorization, 'Bearer sk-or-test');
  assert.equal(orCall.body.model, 'google/gemini-3-pro-image');
  assert.equal(orCall.body.resolution, '2K');
  assert.equal(orCall.body.aspect_ratio, '4:3');
  assert.match(orCall.body.input_references[0].image_url.url, /^data:image\/jpeg;base64,RRRR/);

  // Снимок (без рецепта, скан, правка рендера) — по своему списку, 3D‑кадр — по общему; первый движок — дважды.
  const asked = async (feature) => {
    const from = seen.length;
    assert.equal((await post('/v1/ai/image-edit', { image: reference, recipe: { v: 1, feature } })).status, 200);
    return seen.slice(from).filter((s) => s.url === '/or/images').map((s) => s.body.model);
  };
  for (const feature of ['scan', 'room-edit']) assert.deepEqual(await asked(feature), ['google/broken-image', 'google/broken-image', 'google/gemini-3-pro-image'], feature);
  assert.deepEqual(await asked('room'), ['google/broken-image', 'google/broken-image', 'google/gemini-3-pro-image']);

  // A chosen engine: only that one (owner comparison). OpenAI edits get the reference as a file.
  r = await (await post('/v1/ai/image-edit', { image: reference, prompt: 'фотореализм', engine: 'openai:gpt-image-2.6-sunburst' })).json();
  assert.equal(r.engine, 'openai:gpt-image-2.6-sunburst');
  const oaCall = seen.filter((s) => s.url === '/oa/images/edits').at(-1);
  assert.equal(oaCall.headers.authorization, 'Bearer sk-test');
  assert.match(oaCall.body.multipart, /name="model"\r\n\r\ngpt-image-2.6-sunburst/);
  assert.match(oaCall.body.multipart, /name="image\[\]"; filename="render.jpg"/);

  // FLUX 3 directly: reference in `images`, no web grounding, result polled and downloaded.
  r = await (await post('/v1/ai/image-edit', { image: reference, prompt: 'фотореализм', engine: 'bfl:flux-3-image' })).json();
  assert.equal(r.image, PNG);
  const bflCall = seen.find((s) => s.url === '/bfl/flux-3-image');
  assert.equal(bflCall.headers['x-key'], 'bfl-test');
  assert.deepEqual(bflCall.body.images, [reference]);
  assert.equal(bflCall.body.grounding, false);
  assert.equal(bflCall.body.resolution, 'match_input');

  // Old app versions ask for "flux": the first FLUX engine in order answers.
  r = await (await post('/v1/ai/image-edit', { image: reference, prompt: 'фотореализм', engine: 'flux' })).json();
  assert.equal(r.engine, 'openrouter:black-forest-labs/flux-3-image');

  // An engine that is not set up.
  const missing = await post('/v1/ai/image-edit', { image: reference, prompt: 'x', engine: 'openai:dall-e-2' });
  assert.equal(missing.status, 400);

  // Render models offered in the app: each works with the same key even though the server's list leaves it out.
  // Пределы «запросов в минуту»: приложение держит темп параллельных кадров ниже них.
  assert.deepEqual(caps.rate, { perMinute: 20, perMinutePaid: 60 });
  // Первым — самый быстрый (Nano Banana 3, 12,5 с за кадр 2K), медленные — по выбору «Максимум качества».
  assert.deepEqual(caps.renderModels.map((m) => m.id), [
    'openrouter:google/gemini-nano-banana-3', 'openrouter:google/gemini-3-pro-image',
  ]);
  assert.deepEqual(caps.renderModels.map((m) => m.title), ['Nano Banana 3', 'Nano Banana Pro']);
  // Приложение просит быстрый движок первым (`prefer`): Nano Banana 3 рисует, даже если его нет в списке сервера.
  r = await (await post('/v1/ai/image-edit', { image: reference, prompt: 'фотореализм', prefer: 'openrouter:google/gemini-nano-banana-3', resolution: '2K' })).json();
  assert.equal(r.engine, 'openrouter:google/gemini-nano-banana-3');
  assert.equal(r.title, 'Nano Banana 3');
  assert.equal(seen.filter((s) => s.url === '/or/images').at(-1).body.resolution, '2K');
  assert.match(seen.filter((s) => s.url === '/or/images').at(-1).body.input_references[0].image_url.url, /^data:image\/jpeg;base64,RRRR/);
  // A picked engine from the server's own list goes first, too.
  r = await (await post('/v1/ai/image-edit', { image: reference, prompt: 'фотореализм', prefer: 'openai:gpt-image-2.6-sunburst' })).json();
  assert.equal(r.engine, 'openai:gpt-image-2.6-sunburst');
  // An unknown pick is ignored: the engines in order (the broken one, then Nano Banana Pro).
  r = await (await post('/v1/ai/image-edit', { image: reference, prompt: 'фотореализм', prefer: 'openrouter:someone/expensive-model' })).json();
  assert.equal(r.engine, 'openrouter:google/gemini-3-pro-image');
  assert.equal(seen.filter((s) => s.url === '/or/images' && s.body.model === 'someone/expensive-model').length, 0);
  // The owner's comparison can run a choice that is not in the server's list.
  r = await (await post('/v1/ai/image-edit', { image: reference, prompt: 'фотореализм', engine: 'openrouter:google/gemini-nano-banana-3' })).json();
  assert.equal(r.engine, 'openrouter:google/gemini-nano-banana-3');

  // A picture by description goes to the same engines, without a reference.
  r = await (await post('/v1/ai/image', { prompt: 'дом у моря' })).json();
  assert.equal(r.engine, 'openrouter:google/gemini-3-pro-image');
  assert.equal(seen.filter((s) => s.url === '/or/images').at(-1).body.input_references, undefined);
  // …and the model picked in the app draws it first.
  r = await (await post('/v1/ai/image', { prompt: 'дом у моря', prefer: 'openrouter:google/gemini-nano-banana-3' })).json();
  assert.equal(r.engine, 'openrouter:google/gemini-nano-banana-3');
});

test('pictures by description fall back to Alice AI ART', async (t) => {
  const fake = fakeAPIs();
  const server = startServer(PORT_YANDEX, {
    AI_PROVIDERS: 'yandex', YANDEX_API_KEY: 'k', YANDEX_FOLDER_ID: 'b1folder', YANDEX_BASE: `http://127.0.0.1:${FAKE}/missing,http://127.0.0.1:${FAKE}/ya`,
  });
  t.after(() => { server.child.kill('SIGKILL'); fake.close(); });
  await server.ready;
  const base = `http://127.0.0.1:${PORT_YANDEX}`;
  const caps = await (await fetch(`${base}/v1/ai/capabilities`, { headers })).json();
  assert.deepEqual(caps.imageEngines, []);
  assert.deepEqual(caps.renderModels, [], 'nothing to choose without OpenRouter');
  assert.deepEqual(caps.designModels, []);
  assert.equal(caps.imageGenerate, true);
  const r = await (await fetch(`${base}/v1/ai/image`, { method: 'POST', headers, body: JSON.stringify({ prompt: 'д'.repeat(800) }) })).json();
  assert.equal(r.image, PNG);
  const call = seen.filter((s) => s.url === '/ya/images/generations').at(-1);
  assert.equal(call.headers.authorization, 'Api-Key k');
  assert.equal(call.headers['openai-project'], 'b1folder');
  assert.equal(call.body.model, 'art://b1folder/aliceai-image-art-3.0');
  assert.equal(call.body.prompt.length, 500);
});

test('render by recipe: server-composed rules, role-captioned references, seed only where supported', async (t) => {
  const { composeRecipePrompt, normalizeRecipe } = await import('../src/render-rules.js');
  const { EXACT_RULES, PANORAMA_RULES, SEED_MODEL, seedCapable, modelResolution } = await import('../src/providers/images.js');
  const port = await freePort();
  const fake = fakeAPIs();
  const server = startServer(port, {
    OPENROUTER_API_KEY: 'sk-or-test', OPENROUTER_BASE: `http://127.0.0.1:${FAKE}/or`,
    OPENROUTER_IMAGE_MODELS: 'google/gemini-3-pro-image,bytedance-seed/seedream-5-0-pro', OPENROUTER_RENDER_CHOICES: 'openai/gpt-image-2.6-sunburst',
    OPENAI_API_KEY: 'sk-test', OPENAI_BASE: `http://127.0.0.1:${FAKE}/oa`,
    BFL_API_KEY: 'bfl-test', BFL_BASE: `http://127.0.0.1:${FAKE}/bfl`, BFL_POLL_MS: '20',
    IMAGE_ENGINES: 'openrouter,openai,bfl', IMAGE_RESOLUTION: '2K', IMAGE_SEED_MODELS: '',
  });
  t.after(async () => {
    server.child.kill('SIGKILL'); fake.close();
    (await import('node:fs')).rmSync(`./data-test-images-${port}`, { recursive: true, force: true });
  });
  await server.ready;
  const base = `http://127.0.0.1:${port}`;
  const post = (body) => fetch(`${base}/v1/ai/image-edit`, { method: 'POST', headers, body: JSON.stringify(body) });
  const lastOR = () => seen.filter((s) => s.url === '/or/images').at(-1);

  // Новые версии видят, что сервер собирает правила по рецепту.
  const caps = await (await fetch(`${base}/v1/ai/capabilities`, { headers })).json();
  assert.equal(caps.recipe, 1);

  // Рецепт: инструкция собрана на сервере, до 8 образцов (9-й отброшен), seed не идёт в Gemini.
  const refs = Array.from({ length: 9 }, (_, i) => String.fromCharCode(65 + i).repeat(1500));
  const roles = ['lines', 'anchor', 'product', 'product', 'product', 'product', 'product', 'product', 'product'];
  const recipe = { v: 1, feature: 'live360', view: 'interior', fov: 100, light: 'day', outside: 'sketch', allowDecor: true, roles, attempt: 1 };
  const facts = 'Living room 5.2 x 4.1 m. ' + 'x'.repeat(7000);
  let r = await (await post({ image: reference, prompt: 'legacy prompt is ignored', recipe, facts, references: refs, seed: 12345,
    engine: 'openrouter:google/gemini-3-pro-image', aspectRatio: '1:1', resolution: '2K', requestKey: 'live360:k:p1:f0:a1' })).json();
  assert.equal(r.engine, 'openrouter:google/gemini-3-pro-image');
  let call = lastOR();
  const expected = composeRecipePrompt({ ...normalizeRecipe(recipe), roles: roles.slice(0, 8) }, facts.slice(0, 6000));
  assert.equal(call.body.prompt, expected);
  assert.doesNotMatch(call.body.prompt, /legacy prompt|PRECISION RULES|equirectangular/);
  assert.match(call.body.prompt, /Image 2 is an exact line drawing/);
  assert.match(call.body.prompt, /Image 3 is an approved photo/);
  assert.match(call.body.prompt, /Images 4–9 show the real products/);
  assert.equal(call.body.input_references.length, 9, 'the sketch and 8 references');
  assert.match(call.body.input_references[0].image_url.url, /^data:image\/jpeg;base64,RRRR/);
  assert.match(call.body.input_references[8].image_url.url, /^data:image\/jpeg;base64,HHHH/);
  assert.equal('seed' in call.body, false, 'Gemini takes no seed');
  assert.equal(call.body.aspect_ratio, '1:1');

  // Seedream принимает seed.
  r = await (await post({ image: reference, recipe, facts: 'f', references: refs.slice(0, 2), seed: 12345, prefer: 'openrouter:bytedance-seed/seedream-5-0-pro' })).json();
  assert.equal(r.engine, 'openrouter:bytedance-seed/seedream-5-0-pro');
  call = lastOR();
  assert.equal(call.body.seed, 12345);
  assert.equal(call.body.input_references.length, 3);
  // Неверный seed не уходит.
  for (const seed of [-1, 2_147_483_648, 1.5, '7']) {
    await post({ image: reference, recipe, facts: 'f', seed, prefer: 'openrouter:bytedance-seed/seedream-5-0-pro' });
    assert.equal('seed' in lastOR().body, false, String(seed));
  }

  // Пустой образец выпадает вместе со своей ролью: номера картинок не сбиваются.
  await post({ image: reference, recipe: { v: 1, feature: 'room', roles: ['lines', 'anchor', 'product'] }, references: [refs[0], 'short', refs[2]], engine: 'openrouter:google/gemini-3-pro-image' });
  call = lastOR();
  assert.equal(call.body.input_references.length, 3);
  assert.match(call.body.prompt, /Image 2 is an exact line drawing/);
  assert.match(call.body.prompt, /Image 3 shows a real product placed here/);
  assert.doesNotMatch(call.body.prompt, /approved photo/);
  // Неизвестная роль выпадает вместе со своим образцом; опорное фото остаётся подписанным под своей картинкой.
  await post({ image: reference, recipe: { v: 1, feature: 'room', roles: ['lines', 'depth', 'anchor'] }, references: refs.slice(0, 3), engine: 'openrouter:google/gemini-3-pro-image' });
  call = lastOR();
  assert.equal(call.body.input_references.length, 3);
  assert.match(call.body.input_references[1].image_url.url, /base64,AAAA/);
  assert.match(call.body.input_references[2].image_url.url, /base64,CCCC/, 'the anchor image keeps its own caption');
  assert.match(call.body.prompt, /Image 2 is an exact line drawing/);
  assert.match(call.body.prompt, /Image 3 is an approved photo/);
  assert.doesNotMatch(call.body.prompt, /product/);
  // Образцов больше, чем ролей, — недостающие роли считаются товарами.
  await post({ image: reference, recipe: { v: 1, feature: 'room', roles: ['lines'] }, references: refs.slice(0, 3), engine: 'openrouter:google/gemini-3-pro-image' });
  assert.match(lastOR().body.prompt, /Images 3–4 show the real products/);

  // BFL получает seed, OpenAI — нет.
  await post({ image: reference, recipe, references: [], seed: 77, prefer: 'bfl:flux-3-image' });
  assert.equal(seen.filter((s) => s.url === '/bfl/flux-3-image').at(-1).body.seed, 77);
  await post({ image: reference, recipe, references: [], seed: 77, prefer: 'openai:gpt-image-2.6-sunburst' });
  assert.doesNotMatch(seen.filter((s) => s.url === '/oa/images/edits').at(-1).body.multipart, /name="seed"/);

  // Без рецепта (или с неверным рецептом) — тот же запрос, что раньше: прежняя инструкция + правила точности, до 4 образцов.
  for (const extra of [{}, { recipe: { v: 2, feature: 'room' } }, { recipe: { v: 1, feature: 'unknown' } }]) {
    await post({ image: reference, prompt: 'Photoreal version of this 3D render', references: refs, engine: 'openrouter:google/gemini-3-pro-image', ...extra });
    call = lastOR();
    assert.equal(JSON.stringify(call.body), JSON.stringify({
      model: 'google/gemini-3-pro-image', prompt: `Photoreal version of this 3D render${EXACT_RULES}`, n: 1, aspect_ratio: '4:3', resolution: '2K',
      input_references: [reference, ...refs.slice(0, 4)].map((b64) => ({ type: 'image_url', image_url: { url: `data:image/jpeg;base64,${b64}` } })),
    }));
    assert.match(call.body.prompt, /No glare/);
  }

  // Старая панорама 360° (v1): правила развёртки, а не «прямые остаются прямыми».
  const pano = 'The first image is an exact 360° equirectangular panorama (21:9, the full 360° horizontally) rendered from the 3D model of this room. Turn it into a photorealistic panorama.';
  await post({ image: reference, prompt: pano, engine: 'openrouter:google/gemini-3-pro-image', aspectRatio: '21:9', resolution: '4K' });
  call = lastOR();
  assert.ok(call.body.prompt.startsWith(pano + PANORAMA_RULES));
  assert.doesNotMatch(call.body.prompt, /straight lines stay perfectly straight|PRECISION RULES/i);
  assert.match(call.body.prompt, /ceiling stays flat/);
  assert.equal(call.body.resolution, '4K');

  // Какие модели принимают seed (встроенный список).
  assert.ok(SEED_MODEL.test('bytedance-seed/seedream-5-0-pro'));
  // По каталогу OpenRouter (/images/models, 14.12.2026): Seedream 5.0 Pro / Lite / 4.5, Qwen Image, FLUX.2, FLUX 3 Klein, Krea.
  for (const model of ['bytedance-seed/seedream-5-0-lite', 'bytedance-seed/seedream-4.5', 'qwen/qwen-image-3-pro', 'black-forest-labs/flux.2-pro',
    'black-forest-labs/flux-3-image-klein', 'krea/k3-edit']) assert.ok(seedCapable(model), model);
  for (const model of ['google/gemini-3-pro-image', 'google/gemini-nano-banana-3', 'openai/gpt-image-2.6-sunburst', 'black-forest-labs/flux-3-image',
    'black-forest-labs/flux-3-1-image', 'bytedance-seed/seedream-5-5', 'bytedance-seed/seedream-5-0-flash']) assert.ok(!seedCapable(model), model);

  // Разрешение — только то, что модель умеет: панорама 4K у Seedream 5.0 Pro уходит в 2K (иначе провайдер ответил бы 400).
  assert.equal(modelResolution('bytedance-seed/seedream-5-0-pro', '4K'), '2K');
  assert.equal(modelResolution('bytedance-seed/seedream-5-5', '4K'), '2K');
  assert.equal(modelResolution('bytedance-seed/seedream-5-0-pro', '1K'), '1K');
  assert.equal(modelResolution('bytedance-seed/seedream-5-0-lite', '1K'), '2K');
  assert.equal(modelResolution('bytedance-seed/seedream-5-0-lite', '4K'), '4K');
  for (const model of ['google/gemini-3-pro-image', 'google/gemini-nano-banana-3', 'black-forest-labs/flux-3-image', 'black-forest-labs/flux-3-1-image']) {
    for (const tier of ['1K', '2K', '4K']) assert.equal(modelResolution(model, tier), tier, `${model} ${tier}`);
  }
  assert.equal(modelResolution('google/gemini-3-pro-image', 'huge'), '2K');
  await post({ image: reference, recipe, facts: 'f', prefer: 'openrouter:bytedance-seed/seedream-5-0-pro', aspectRatio: '21:9', resolution: '4K' });
  call = lastOR();
  assert.equal(call.body.model, 'bytedance-seed/seedream-5-0-pro');
  assert.equal(call.body.resolution, '2K');

  // GPT Image через OpenRouter: качество high и JPEG 95 (ответ в разы меньше PNG); разрешения у неё нет.
  await post({ image: reference, recipe, facts: 'f', prefer: 'openrouter:openai/gpt-image-2.6-sunburst' });
  call = lastOR();
  assert.equal(call.body.model, 'openai/gpt-image-2.6-sunburst');
  assert.equal(call.body.quality, 'high');
  assert.equal(call.body.output_format, 'jpeg');
  assert.equal(call.body.output_compression, 95);
  assert.equal(call.body.resolution, undefined);
});

test('render by recipe: own free quota, cached repeats are free, a frame never costs more than the price shown', async (t) => {
  const fs = await import('node:fs');
  const FAKE_COST = await freePort(), FREE = await freePort(), PAIDPORT = await freePort();
  let cost = 0.01;
  const fake = http.createServer(async (req, res) => {
    for await (const chunk of req) void chunk;
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ created: 1, data: [{ b64_json: PNG, media_type: 'image/png' }], usage: { cost } }));
  }).listen(FAKE_COST);
  const engineEnv = { OPENROUTER_API_KEY: 'sk-or-test', OPENROUTER_BASE: `http://127.0.0.1:${FAKE_COST}/or`, OPENROUTER_IMAGE_MODELS: 'google/gemini-3-pro-image', IMAGE_ENGINES: 'openrouter', IMAGE_RESOLUTION: '2K' };
  const PAYER = '0aa1bb2cc3dd4ee5ff70', OVER = '0aa1bb2cc3dd4ee5ff71';
  const paidDir = `./data-test-images-${PAIDPORT}`;
  fs.rmSync(paidDir, { recursive: true, force: true });
  fs.mkdirSync(paidDir, { recursive: true });
  fs.writeFileSync(`${paidDir}/billing.json`, JSON.stringify({ accounts: {
    [PAYER]: { code: 'SP-TEST', credits: 1000, createdAt: new Date().toISOString(), welcomePending: false, netRub: 100_000, costRub: 0, freeRub: 0 },
    // Расход почти дошёл до оплаты (100 ₽ запаса): следующий платный кадр остановит платные функции.
    [OVER]: { code: 'SP-OVER', credits: 100, createdAt: new Date().toISOString(), welcomePending: false, netRub: 0, costRub: 99, freeRub: 0 },
  }, refs: {}, welcome: {} }));
  const free = startServer(FREE, { ...engineEnv, LIMIT_IMAGE_EDIT: '1', LIMIT_IMAGE_EDIT_RECIPE: '2' });
  const paid = startServer(PAIDPORT, { ...engineEnv, BILLING_ENABLED: '1' });
  t.after(() => {
    free.child.kill('SIGKILL'); paid.child.kill('SIGKILL'); fake.close();
    for (const port of [FREE, PAIDPORT]) fs.rmSync(`./data-test-images-${port}`, { recursive: true, force: true });
  });
  await Promise.all([free.ready, paid.ready]);
  const recipe = { v: 1, feature: 'live360', view: 'interior', roles: ['lines', 'anchor', 'outside', 'product', 'product', 'product', 'product', 'product'] };

  // Без оплаты: правка фото — квота LIMIT_IMAGE_EDIT, кадры по рецепту — своя квота LIMIT_IMAGE_EDIT_RECIPE.
  const postFree = (body) => fetch(`http://127.0.0.1:${FREE}/v1/ai/image-edit`, { method: 'POST', headers, body: JSON.stringify(body) });
  assert.equal((await postFree({ image: reference, prompt: 'Photoreal version of this 3D render' })).status, 200);
  assert.equal((await postFree({ image: reference, prompt: 'Photoreal version of this 3D render' })).status, 429, 'the legacy quota is 1');
  assert.equal((await postFree({ image: reference, recipe, requestKey: 'live360:q:1' })).status, 200, 'recipe frames have their own quota');
  assert.equal((await postFree({ image: reference, recipe, requestKey: 'live360:q:2' })).status, 200);
  const again = await postFree({ image: reference, recipe, requestKey: 'live360:q:2' });
  assert.equal(again.status, 200, 'a repeat by the task key comes from the cache without quota');
  assert.equal((await again.json()).cached, true);
  const over = await postFree({ image: reference, recipe, requestKey: 'live360:q:3' });
  assert.equal(over.status, 429);
  assert.match((await over.json()).error, /\(2\)/);

  // С оплатой (цена по размеру задачи): цена кадра в таблице — по обычной инструкции (≈ 6 000 знаков) и 3 образцам.
  const payHeaders = { 'X-Install-ID': PAYER, 'Content-Type': 'application/json', 'X-App-Pricing': '2' };
  const me = async () => (await (await fetch(`http://127.0.0.1:${PAIDPORT}/v1/billing/me`, { headers: payHeaders })).json());
  const pricing = await import('../src/pricing.js');
  const table = (await me()).pricing.frames;
  const shown = table['openrouter:google/gemini-3-pro-image']['2K'];
  assert.equal(shown, pricing.creditsForUsd('imageEdit', pricing.frameUsd('google/gemini-3-pro-image', '2K', { promptChars: 6_000, references: 3 })));
  assert.equal(shown, 4, 'Nano Banana Pro 2K: $0.142 + input ≈ 14.4 ₽ × 2.5 / 10 ₽ → 4 credits, not 5 (the longest prompt) and not doubled');
  assert.equal((await me()).pricing.redrawsFree, true, 'the app shows frames only, without a reserve for redraws');
  const postPaid = (body) => fetch(`http://127.0.0.1:${PAIDPORT}/v1/ai/image-edit`, { method: 'POST', headers: payHeaders, body: JSON.stringify(body) });
  const refs = Array.from({ length: 8 }, (_, i) => String.fromCharCode(65 + i).repeat(1500));
  const big = { image: reference, recipe: { ...recipe, style: 's'.repeat(400), setting: 'p'.repeat(400), fix: 'f'.repeat(600) }, facts: 'x'.repeat(9_000), references: refs, resolution: '2K' };
  // Провайдер насчитал много — доплата по факту только до цены на кнопке.
  cost = 5;
  let before = (await me()).credits;
  let r = await postPaid({ ...big, engine: 'auto', requestKey: 'walk:cap:1' });
  assert.equal(r.status, 200, await r.clone().text());
  assert.equal(before - (await me()).credits, shown, 'auto: never more than the price of the first engine');
  before = (await me()).credits;
  r = await postPaid({ ...big, engine: 'openrouter:google/gemini-3-pro-image', requestKey: 'walk:cap:2' });
  assert.equal(r.status, 200);
  assert.equal(before - (await me()).credits, shown, 'pinned engine: never more than its price');
  // Вышло дёшево — лишнее возвращается: итог по факту, меньше цены на кнопке.
  cost = 0.01;
  before = (await me()).credits;
  r = await postPaid({ ...big, engine: 'auto', requestKey: 'walk:cap:3' });
  assert.equal(r.status, 200);
  const charged = before - (await me()).credits;
  assert.equal(charged, pricing.creditsForUsd('imageEdit', 0.01));
  assert.ok(charged < shown);
  // Повтор по ключу задачи — бесплатно.
  before = (await me()).credits;
  r = await postPaid({ ...big, engine: 'auto', requestKey: 'walk:cap:3' });
  assert.equal((await r.json()).cached, true);
  assert.equal((await me()).credits, before);
  // Перерисовка после проверки геометрии («…:a2», «…:a3» после оплаченного «…:a1») — за счёт сервера.
  cost = 0.15;
  before = (await me()).credits;
  r = await postPaid({ ...big, engine: 'auto', requestKey: 'walk:fix:1:a1' });
  assert.equal(r.status, 200);
  const first = before - (await me()).credits;
  assert.ok(first > 0, 'the first attempt is paid');
  before = (await me()).credits;
  r = await postPaid({ ...big, engine: 'auto', requestKey: 'walk:fix:1:a2' });
  assert.equal(r.status, 200);
  r = await postPaid({ ...big, engine: 'auto', requestKey: 'walk:fix:1:a3' });
  assert.equal(r.status, 200);
  assert.equal((await me()).credits, before, 'geometry redraws of a paid frame are free');
  // То же у фото без рецепта: окно съехало — «…:a2» бесплатно.
  const photo = { image: reference, prompt: 'Redesign THIS living room', resolution: '2K' };
  r = await postPaid({ ...photo, requestKey: 'photodesign:1:a1' });
  assert.equal(r.status, 200);
  before = (await me()).credits;
  r = await postPaid({ ...photo, requestKey: 'photodesign:1:a2' });
  assert.equal(r.status, 200);
  assert.equal((await me()).credits, before, 'a redraw of a photo design is free too');
  // Другой исходный кадр под ключом перерисовки — это новый кадр, он платный.
  r = await postPaid({ ...big, image: `${reference}AAAA`, engine: 'auto', requestKey: 'walk:fix:3:a1' });
  before = (await me()).credits;
  r = await postPaid({ ...big, image: `${reference}BBBB`, engine: 'auto', requestKey: 'walk:fix:3:a2' });
  assert.equal(r.status, 200);
  assert.ok((await me()).credits < before, 'a different frame is not a free redraw');
  before = (await me()).credits;
  // Без оплаченной первой попытки «…:a2» — обычный платный кадр (подделанный ключ не даёт бесплатных кадров).
  r = await postPaid({ ...big, engine: 'auto', requestKey: 'walk:fix:2:a2' });
  assert.equal(r.status, 200);
  assert.ok((await me()).credits < before, 'no free redraw without the paid first attempt');
  // «Перерисовать бесплатно» у готового рендера: «<кадр>:r1:a1» после оплаченного «<кадр>:a1» — за счёт сервера, один раз.
  before = (await me()).credits;
  r = await postPaid({ ...big, engine: 'auto', requestKey: 'render:studio-k1:0:r1:a1' });
  assert.equal(r.status, 409, 'no user redraw without the paid render');
  assert.match((await r.json()).error, /перерисовка/);
  assert.equal((await me()).credits, before, 'a refused user redraw is not charged');
  r = await postPaid({ ...big, engine: 'auto', requestKey: 'render:studio-k1:0:a1' });
  assert.equal(r.status, 200);
  assert.ok((await me()).credits < before, 'the render itself is paid');
  before = (await me()).credits;
  r = await postPaid({ ...big, engine: 'auto', requestKey: 'render:studio-k1:0:r1:a1' });
  assert.equal(r.status, 200, await r.clone().text());
  assert.notEqual((await r.json()).cached, true, 'a new picture, not the cached render');
  r = await postPaid({ ...big, engine: 'auto', requestKey: 'render:studio-k1:0:r1:a2' });
  assert.equal(r.status, 200);
  assert.equal((await me()).credits, before, 'the user redraw and its geometry retries are free');
  // Тот же ключ ещё раз — готовая перерисовка из кэша, без второй новой картинки; «:r2» и перерисовка перерисовки — не даём.
  r = await postPaid({ ...big, engine: 'auto', requestKey: 'render:studio-k1:0:r1:a1' });
  assert.equal((await r.json()).cached, true);
  r = await postPaid({ ...big, engine: 'auto', requestKey: 'render:studio-k1:0:r2:a1' });
  assert.equal(r.status, 409);
  r = await postPaid({ ...big, engine: 'auto', requestKey: 'render:studio-k1:0:r1:r1:a1' });
  assert.equal(r.status, 409);
  assert.equal((await me()).credits, before, 'nothing charged for refused redraws');
  // Платные функции остановлены (расход больше оплаты): «Перерисовать бесплатно» называет эту причину, а не «уже использована».
  const postOver = (body) => fetch(`http://127.0.0.1:${PAIDPORT}/v1/ai/image-edit`, { method: 'POST', headers: { ...payHeaders, 'X-Install-ID': OVER }, body: JSON.stringify(body) });
  r = await postOver({ ...big, engine: 'auto', requestKey: 'render:over-k:0:a1' });
  assert.equal(r.status, 200, 'the last paid frame still goes through');
  r = await postOver({ ...big, engine: 'auto', requestKey: 'render:over-k:0:r1:a1' });
  assert.equal(r.status, 402);
  assert.match((await r.json()).error, /приостановлены/);
});

test('render by recipe: a pinned engine dearer than the first one is billed at most the price the app shows (the first engine)', async (t) => {
  const fs = await import('node:fs');
  const FAKE_PIN = await freePort(), PIN = await freePort();
  const models = [];
  const fake = http.createServer(async (req, res) => {
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    try { models.push(JSON.parse(Buffer.concat(chunks).toString('utf8')).model); } catch { models.push(null); }
    if (models.at(-1) === 'google/gemini-nano-banana-3') { res.writeHead(502, { 'Content-Type': 'application/json' }); res.end('{}'); return; }
    res.writeHead(200, { 'Content-Type': 'application/json' });
    // Провайдер насчитал много: без потолка доплата по факту дошла бы до цены закреплённого (дорогого) движка.
    res.end(JSON.stringify({ created: 1, data: [{ b64_json: PNG, media_type: 'image/png' }], usage: { cost: 5 } }));
  }).listen(FAKE_PIN);
  const PAYER = '0aa1bb2cc3dd4ee5ff71';
  const dir = `./data-test-images-${PIN}`;
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(dir, { recursive: true });
  // LOW — на балансе ровно цена кадра 1K первого движка (2 кредита): запаса на доплату нет, дорогой закреплённый движок
  // всё равно рисует (бюджет расхода — по его цене), а списывается не больше цены на кнопке.
  const LOW = '0aa1bb2cc3dd4ee5ff72', SPARE = '0aa1bb2cc3dd4ee5ff73';
  const acc = (code, credits) => ({ code, credits, createdAt: new Date().toISOString(), welcomePending: false, netRub: 100_000, costRub: 0, freeRub: 0 });
  fs.writeFileSync(`${dir}/billing.json`, JSON.stringify({ accounts: { [PAYER]: acc('SP-TEST', 1000), [LOW]: acc('SP-LOW', 2), [SPARE]: acc('SP-SPARE', 2) }, refs: {}, welcome: {} }));
  // Первый движок сервера (его цену показывает приложение) дешевле второго.
  const server = startServer(PIN, { OPENROUTER_API_KEY: 'sk-or-test', OPENROUTER_BASE: `http://127.0.0.1:${FAKE_PIN}/or`,
    OPENROUTER_IMAGE_MODELS: 'black-forest-labs/flux-3-image,google/gemini-3-pro-image', IMAGE_ENGINES: 'openrouter', IMAGE_RESOLUTION: '2K', BILLING_ENABLED: '1' });
  t.after(() => { server.child.kill('SIGKILL'); fake.close(); fs.rmSync(dir, { recursive: true, force: true }); });
  await server.ready;

  const payHeaders = { 'X-Install-ID': PAYER, 'Content-Type': 'application/json', 'X-App-Pricing': '2' };
  const me = async () => (await (await fetch(`http://127.0.0.1:${PIN}/v1/billing/me`, { headers: payHeaders })).json());
  const { pricing } = await me();
  const FLUX = 'openrouter:black-forest-labs/flux-3-image', GEMINI = 'openrouter:google/gemini-3-pro-image';
  assert.equal(pricing.defaultEngine, FLUX);
  for (const resolution of ['1K', '2K']) {
    assert.ok(pricing.frames[GEMINI][resolution] > pricing.frames[FLUX][resolution], `${resolution}: the pinned engine is dearer`);
  }
  // 4K: FLUX 3 по прайсу OpenRouter ($0,607 за кадр) дороже Nano Banana Pro — потолок списания тогда цена закреплённого.
  assert.ok(pricing.frames[FLUX]['4K'] > pricing.frames[GEMINI]['4K'], '4K: FLUX 3 is the dearer one');
  const post = (body) => fetch(`http://127.0.0.1:${PIN}/v1/ai/image-edit`, { method: 'POST', headers: payHeaders, body: JSON.stringify(body) });
  const recipe = { v: 1, feature: 'house360', view: 'exterior', roles: ['lines'] };
  const frame = { image: reference, recipe, facts: 'Two-storey house in pines.', references: ['L'.repeat(1500)] };
  const cases = [
    { engine: GEMINI, resolution: '2K', model: 'google/gemini-3-pro-image' },
    { engine: GEMINI, resolution: '4K', model: 'google/gemini-3-pro-image' },
    { engine: 'auto', resolution: '2K', model: 'black-forest-labs/flux-3-image' },
    { engine: FLUX, resolution: '2K', model: 'black-forest-labs/flux-3-image' },
  ];
  for (const [i, c] of cases.entries()) {
    const before = (await me()).credits;
    const r = await post({ ...frame, engine: c.engine, resolution: c.resolution, requestKey: `house360:pin:${i}` });
    assert.equal(r.status, 200, await r.clone().text());
    assert.equal((await r.json()).engine, c.engine === 'auto' ? FLUX : c.engine, 'the pinned engine still draws');
    assert.equal(models.at(-1), c.model);
    // Не дороже цены на кнопке (первый движок) и не дороже цены движка, который рисует.
    const shown = Math.min(pricing.frames[FLUX][c.resolution], pricing.frames[c.engine === 'auto' ? FLUX : c.engine][c.resolution]);
    assert.equal(before - (await me()).credits, shown, `${c.engine} ${c.resolution}: billed at most the price shown in the app`);
  }

  // Мало кредитов: закреплённый дорогой движок не упирается в бюджет вызова (не 413), списано — цена на кнопке.
  assert.equal(pricing.frames[FLUX]['1K'], 2);
  assert.ok(pricing.frames[GEMINI]['1K'] > 2);
  const lowHeaders = { ...payHeaders, 'X-Install-ID': LOW };
  const low = await fetch(`http://127.0.0.1:${PIN}/v1/ai/image-edit`, { method: 'POST', headers: lowHeaders,
    body: JSON.stringify({ ...frame, engine: GEMINI, resolution: '1K', requestKey: 'house360:pin:low' }) });
  assert.equal(low.status, 200, await low.clone().text());
  assert.equal((await low.json()).engine, GEMINI);
  assert.equal(models.at(-1), 'google/gemini-3-pro-image');
  assert.equal((await (await fetch(`http://127.0.0.1:${PIN}/v1/billing/me`, { headers: lowHeaders })).json()).credits, 0);

  // Снимок: первый движок упал — запасной дороже первого рисует и при пустом балансе, цена прежняя.
  const spareHeaders = { ...payHeaders, 'X-Install-ID': SPARE };
  const spare = await fetch(`http://127.0.0.1:${PIN}/v1/ai/image-edit`, { method: 'POST', headers: spareHeaders,
    body: JSON.stringify({ image: reference, prompt: 'фотореализм', requestKey: 'edit:pin:spare' }) });
  assert.equal(spare.status, 200, await spare.clone().text());
  assert.equal((await spare.json()).engine, GEMINI);
  assert.equal((await (await fetch(`http://127.0.0.1:${PIN}/v1/billing/me`, { headers: spareHeaders })).json()).credits, 0);

  // Без рецепта (правка фото по старой инструкции) потолка нет: платится по факту, как раньше.
  const before = (await me()).credits;
  const legacy = await post({ image: reference, prompt: 'Photoreal version of this 3D render', engine: GEMINI, requestKey: 'edit:pin:legacy' });
  assert.equal(legacy.status, 200);
  assert.ok(before - (await me()).credits > pricing.frames[FLUX]['2K'], 'legacy edits are not capped by the recipe rule');
});

test('быстрый движок по умолчанию: Nano Banana 3 первым; у снимков свои запасные; кадр дешевле Pro', async (t) => {
  const { config } = await import('../src/config.js');
  const { frameEngines, engineCost } = await import('../src/providers/images.js');
  const { frameUsd } = await import('../src/pricing.js');
  if (process.env.OPENROUTER_IMAGE_MODELS || process.env.OPENROUTER_RENDER_CHOICES) return;
  const before = { apiKey: config.openrouter.apiKey, order: config.images.order };
  t.after(() => { config.openrouter.apiKey = before.apiKey; config.images.order = before.order; });
  Object.assign(config.openrouter, { apiKey: 'sk-or-test' });
  config.images.order = ['openrouter'];
  const NB3 = 'gemini-nano-banana-3', PRO = 'gemini-3-pro-image', FLUX = 'flux-3-1-image';
  const chain = (options) => frameEngines(options).map((e) => e.model.split('/')[1]);
  // Первый дважды, потом Nano Banana Pro, у 3D‑кадра — ещё и FLUX; выбранный в приложении — первым.
  assert.deepEqual(chain({}), [NB3, NB3, PRO, FLUX]);
  assert.deepEqual(chain({ photo: true }), [NB3, NB3, PRO]);
  assert.deepEqual(chain({ photo: true, prefer: `openrouter:google/${PRO}` }), [PRO, NB3, NB3]);
  assert.deepEqual(chain({ prefer: `openrouter:google/${NB3}` }), [NB3, NB3, PRO, FLUX]);
  // Движок, закреплённый за домом: дважды он сам, остальные — на третьем сроке; без рецепта — только он.
  const pinned = frameEngines({ requested: `openrouter:google/${PRO}`, recipe: true });
  assert.deepEqual(pinned.map((e) => [e.model.split('/')[1], e.after || 1]), [[PRO, 1], [PRO, 1], [NB3, 2], [NB3, 1], [FLUX, 1]]);
  // За домом прежние сборки закрепляли и случайный запасной: такой дом рисуется обычным порядком.
  for (const id of [`openrouter:black-forest-labs/${FLUX}`, 'openrouter:bytedance-seed/seedream-5-0-pro']) assert.deepEqual(chain({ requested: id, recipe: true }), [NB3, NB3, PRO, FLUX], id);
  assert.deepEqual(chain({ requested: `openrouter:google/${PRO}` }), [PRO]);
  // Не дороже прежнего первого движка: человек за быстрый кадр платит меньше.
  for (const r of ['1K', '2K', '4K']) assert.ok(frameUsd('google/gemini-nano-banana-3', r) < frameUsd('google/gemini-3-pro-image', r), r);
  assert.ok(engineCost({ vendor: 'openrouter', model: 'google/gemini-nano-banana-3' }) < engineCost({ vendor: 'openrouter', model: 'google/gemini-3-pro-image' }));
});

test('второй запрос тому же движку уходит другому поставщику', async (t) => {
  const { config } = await import('../src/config.js');
  const { renderWithFallback, resetEngineHealth } = await import('../src/providers/images.js');
  const original = { fetch: globalThis.fetch, collection: config.openrouter.dataCollection };
  const sent = [];
  globalThis.fetch = async (url, options) => {
    sent.push(JSON.parse(options.body));
    return sent.length < 3 ? new Response('{}', { status: 503 }) : new Response(JSON.stringify({ data: [{ b64_json: PNG }] }), { status: 200 });
  };
  resetEngineHealth();
  t.after(() => { globalThis.fetch = original.fetch; config.openrouter.dataCollection = original.collection; resetEngineHealth(); });
  config.openrouter.dataCollection = 'deny';
  const engine = (model) => ({ id: `openrouter:${model}`, vendor: 'openrouter', model });
  const nb3 = engine('google/gemini-nano-banana-3');
  await renderWithFallback([nb3, nb3, engine('google/gemini-3-pro-image')], { image: reference, prompt: 'x' });
  const deny = { data_collection: 'deny' };
  assert.deepEqual(sent.map((body) => body.provider), [deny, { ignore: ['google-ai-studio'], ...deny }, deny]);
});

test('«Дизайн по фото»: инструкция выпущенных сборок переделывается в ту, что держит дверь и окно', async () => {
  const { precisePrompt } = await import('../src/providers/images.js');
  const old = (room, style = ' in warm minimalism: light oak.') => `Redesign THIS ${room} from the photo as a finished, professionally designed interior${style.replace(/\.$/, '')}. Keep exactly: the camera position and lens, the room's geometry. Requested: синие стены. Do not change the room's geometry: walls stay. Quality of a top studio (Corona / V-Ray).`;
  const text = precisePrompt(`${old('living room')}\n\nCLIENT'S OWN MATERIALS — mandatory. Image 2 is a tile.`);
  assert.match(text, /^Image 1 is a phone photo of a real room\..* used as a living room:/);
  assert.match(text, /FIXED, copied from image 1 .*every door leaf with its opening/);
  assert.match(text, / Style: warm minimalism: light oak\. /);
  assert.match(text, /\n\nRequested: синие стены\.\n\n/);
  assert.match(text, /\n\nCLIENT'S OWN MATERIALS — mandatory\. Image 2 is a tile\.$/);
  assert.doesNotMatch(text, /Corona|PRECISION RULES|Redesign THIS/);
  assert.equal(precisePrompt(text), text, 'the new text sent by a new app stays as it is');
  assert.doesNotMatch(precisePrompt(old('bedroom', '')), / Style: /);
  // «Что оставить?»: отмеченные «Пол» и «Потолок» — среди неизменного, снятая «Окно и дверь» разрешает новые рамы и полотна.
  const keep = (list) => precisePrompt(old('kitchen').replace('синие стены', `синие стены. Keep exactly as in the photo: ${list}`));
  const usual = 'windows and doors (position, size, frames), pipes, risers, sockets and switches';
  assert.match(keep(usual), /NEW: finishes of the walls, floor and ceiling, ceiling lights,/);
  assert.match(keep(`${usual}, the ceiling, the floor covering`), /FIXED, .*; the floor covering with its material.*; the ceiling with its finish[\s\S]*NEW: finishes of the walls, furniture/);
  assert.match(keep('the floor covering'), /new frames, sills and door leaves are allowed/);
  assert.doesNotMatch(keep('the floor covering'), /every socket and switch/);
  for (const prompt of [old('house facade'), 'Edit THIS photo of a kitchen. Keep everything as it is.']) {
    assert.ok(precisePrompt(prompt).startsWith(prompt), prompt.slice(0, 40));
    assert.match(precisePrompt(prompt), /PRECISION RULES/);
  }
});
