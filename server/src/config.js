// Settings come only from environment variables (.env on the server). Keys never go into the app.
const env = process.env;
const int = (name, fallback) => {
  const value = Number.parseInt(env[name] ?? '', 10);
  return Number.isFinite(value) ? value : fallback;
};
/** Значение из настроек, если это не прежнее умолчание: оно лежит в .env у всех, кто начинал с .env.example. */
const own = (name, standard) => ((env[name] ?? '').trim() === standard ? '' : env[name]);

export const config = {
  port: int('PORT', 8080),
  /** Только для Caddy на этом же сервере: снаружи сервер доступен лишь по HTTPS. HOST=0.0.0.0 ставит Dockerfile — для контейнера. */
  host: (env.HOST || '127.0.0.1').trim(),
  /** Optional shared token the app sends in X-App-Token (filters random bots; real protection = limits below). */
  appToken: env.APP_TOKEN || '',
  /** Order of text providers: the first that works answers, the next is the fallback. Providers without keys are skipped. */
  providers: (env.AI_PROVIDERS || 'openrouter,gigachat,yandex').split(',').map((s) => s.trim().toLowerCase()).filter(Boolean),
  dataDir: env.DATA_DIR || './data',

  /** OpenRouter (or another OpenAI-compatible gateway): the first model answers, the others are automatic fallbacks. */
  openrouter: {
    /** Cheap, fast model(s) for the in-app helper: quick answers, hints, photos. */
    helperModels: (env.OPENROUTER_HELPER_MODELS || 'anthropic/claude-haiku-5.5').split(',').map((s) => s.trim()).filter(Boolean),
    /**
     * Голосовой помощник (/v1/ai/assistant): первая модель отвечает, следующая — запасная: первая молчит или отказала
     * (providers/openrouter.js, quickJSON). Свой список помощника действует и здесь.
     */
    assistantModels: (env.OPENROUTER_ASSISTANT_MODELS || own('OPENROUTER_HELPER_MODELS', 'anthropic/claude-haiku-5.5') || 'anthropic/claude-haiku-5.5,deepseek/deepseek-v4.1-flash-1214')
      .split(',').map((s) => s.trim()).filter(Boolean),
    /** Первого слова нет дольше стольких мс — такой же запрос рядом, через столько же — к запасной модели. 0 — ждать одну. */
    assistantTwinMs: Math.max(0, int('ASSISTANT_TWIN_MS', 4_000)),
    /** Прогрев подсказки, когда приложение открывают после перерыва (assistant.js); ASSISTANT_WARM=0 — не надо. */
    assistantWarm: env.ASSISTANT_WARM !== '0',
    /** Размышление голосового помощника: low — быстро (ответ голосом ждут); не зависит от OPENROUTER_EFFORT. */
    assistantEffort: (env.OPENROUTER_ASSISTANT_EFFORT || 'low').trim().toLowerCase(),
    /**
     * Озвучка ответов помощника (/v1/ai/tts через OpenRouter). Голос один: говорит первая модель списка, следующие — только
     * если у первой нет голоса нужного пола и языка; при сбое — ещё раз тем же голосом, а не другим. Первая — разговорная
     * модель ElevenLabs (живая интонация, русский; голоса — Maisie и Eddie, providers/openrouter.js; ≈0,15 с на фразу).
     * Стандартные голоса ElevenLabs отключаются 31.12.2026, поэтому заданы ID голосов из библиотеки, а не имена стандартных.
     */
    ttsModels: (env.OPENROUTER_TTS_MODELS || 'elevenlabs/eleven-v3-conversational,microsoft/mai-voice-2.1-flash')
      .split(',').map((s) => s.trim()).filter(Boolean),
    apiKey: env.OPENROUTER_API_KEY || '',
    base: (env.OPENROUTER_BASE || 'https://openrouter.ai/api/v1').trim().replace(/\/$/, ''),
    models: (env.OPENROUTER_MODELS || 'anthropic/claude-opus-5.5,openai/gpt-6.2-astra,google/gemini-4-carbon')
      .split(',').map((s) => s.trim()).filter(Boolean),
    /** low | medium | high | xhigh | max; empty — medium for designs and chat, high for the rest. Чтение снимков — photo-tools.js. */
    effort: env.OPENROUTER_EFFORT || '',
    /** deny — only providers that do not store prompts (photos and plans of clients). */
    dataCollection: (env.OPENROUTER_DATA_COLLECTION || '').toLowerCase(),
    /** Image models for the photoreal render, in order: the first answers, the next ones step in when it fails or is silent.
     *  Кадр 2K: Nano Banana 3 — обычно 13–22 с ($0,066), ближе всех к фотографии; FLUX 3.1 — 10–13 с ($0,045). */
    imageModels: (env.OPENROUTER_IMAGE_MODELS || 'google/gemini-nano-banana-3,google/gemini-3-pro-image,black-forest-labs/flux-3-1-image')
      .split(',').map((s) => s.trim()).filter(Boolean),
    /** То же для снимков (дизайн по фото, скан, правка рендера): только движки, у которых окна и двери остаются на местах. */
    photoImageModels: (env.OPENROUTER_PHOTO_IMAGE_MODELS || 'google/gemini-nano-banana-3,google/gemini-3-pro-image')
      .split(',').map((s) => s.trim()).filter(Boolean),
    /** on — счёт и дефекты читает Claude Opus 5.6: точнее, но поставщик хранит его запросы до 30 дней. */
    photoOpus: (env.PHOTO_OPUS || '').trim().toLowerCase() === 'on',
    /** Инструменты чтения снимков (count_result, defects…), которые идут по-старому: и модель, и подсказка, и схема. */
    photoReadersOff: (env.PHOTO_READERS_OFF || '').split(',').map((s) => s.trim()).filter(Boolean),
    /** Models the app offers on the «Дизайн» step for the concept and the layout: the chosen one answers first,
     *  the models above stay as fallbacks. All of them work with the same OpenRouter key. */
    designChoices: (env.OPENROUTER_DESIGN_CHOICES || 'anthropic/claude-opus-5.5,anthropic/claude-sonnet-5.5,openai/gpt-6.2-astra,google/gemini-4-carbon')
      .split(',').map((s) => s.trim()).filter(Boolean),
    /** Image models the app offers for the 3D render: the chosen one draws first, the engines below stay as fallbacks. */
    renderChoices: (env.OPENROUTER_RENDER_CHOICES || 'google/gemini-nano-banana-3,google/gemini-3-pro-image')
      .split(',').map((s) => s.trim()).filter(Boolean),
  },

  /** Picture engines in order: openrouter (its image models), openai, bfl — each only when its key is set. */
  images: {
    order: (env.IMAGE_ENGINES || 'openrouter,openai,bfl').split(',').map((s) => s.trim().toLowerCase()).filter(Boolean),
    /** 1K, 2K or 4K for models that take a resolution (Nano Banana: the same price for 1K and 2K). */
    resolution: (env.IMAGE_RESOLUTION || '2K').toUpperCase(),
    /**
     * Общий срок одного кадра на сервере (все движки вместе): дольше — честная ошибка «Повторить», а не вечное ожидание.
     * Меньше ожидания приложения (285 с), поэтому ответ всегда успевает дойти до iPhone. Кадр 4K рисуется дольше.
     */
    deadlineMs: Number(env.IMAGE_DEADLINE_MS || 120_000),
    deadlineMs4K: Number(env.IMAGE_DEADLINE_MS_4K || 180_000),
    /** Движок молчит дольше этого — параллельно запускается следующий (если кадр помещается в бюджет), берём первый готовый:
     *  90 % кадров Nano Banana 3 готовы за 25–31 с. */
    hedgeMs: Number(env.IMAGE_HEDGE_MS || 30_000),
    hedgeMs4K: Number(env.IMAGE_HEDGE_MS_4K || 45_000),
    /** Движок, который в среднем рисует дольше этого, стоит в очереди после остальных. */
    slowMs: Number(env.IMAGE_SLOW_MS || 60_000),
    /** Движок, который два раза подряд ответил ошибкой или уступил запасному, на это время уходит в конец очереди. */
    cooldownMs: Number(env.IMAGE_COOLDOWN_MS || 120_000),
    /**
     * Модели, которым передаётся seed (одинаковый «почерк» кадров одного дома): части названий через запятую.
     * Пусто — встроенный список (seedream, qwen-image, flux.2-, flux-3-image-klein); gemini и gpt-image seed не принимают.
     */
    seedModels: (env.IMAGE_SEED_MODELS || '').split(',').map((s) => s.trim().toLowerCase()).filter(Boolean),
  },

  /** Hermes agent: встроенный помощник СтройПлан 3D (профиль artstroy, OpenAI-API на этом же хосте). */
  hermes: {
    apiKey: env.HERMES_API_KEY || '',
    base: (env.HERMES_AI_BASE || 'http://127.0.0.1:8642/p/artstroy/v1').trim().replace(/\/$/, ''),
  },

  /** Hermes JSON-профиль (smeta-json) для сметы по документам и цен: строгий JSON, веб-поиск. */
  hermesJson: {
    base: (env.HERMES_JSON_BASE || '').trim().replace(/\/$/, ''),
    apiKey: env.HERMES_JSON_API_KEY || '',
  },

  gigachat: {
    authKey: env.GIGACHAT_AUTH_KEY || '',
    scope: env.GIGACHAT_SCOPE || 'GIGACHAT_API_PERS',
    model: env.GIGACHAT_MODEL || 'GigaChat-2-Max',
    oauthURL: env.GIGACHAT_OAUTH_URL || 'https://ngw.devices.sberbank.ru:9443/api/v2/oauth',
    /** Several base URLs are documented; the first that answers is remembered. */
    bases: (env.GIGACHAT_BASE || 'https://api.giga.chat/api/v1,https://api.giga.chat/v1,https://gigachat.devices.sberbank.ru/api/v1')
      .split(',').map((s) => s.trim().replace(/\/$/, '')).filter(Boolean),
  },

  yandex: {
    apiKey: env.YANDEX_API_KEY || '',
    folderId: env.YANDEX_FOLDER_ID || '',
    model: env.YANDEX_MODEL || 'yandexgpt/latest',
    visionModel: env.YANDEX_VISION_MODEL || 'qwen3.6-35b-a3b',
    artModel: env.YANDEX_ART_MODEL || 'aliceai-image-art-3.0',
    bases: (env.YANDEX_BASE || 'https://ai.api.cloud.yandex.net/v1,https://llm.api.cloud.yandex.net/v1')
      .split(',').map((s) => s.trim().replace(/\/$/, '')).filter(Boolean),
    /** SpeechKit (озвучка помощника, API v3): тот же ключ и каталог; сервисному аккаунту нужна роль ai.speechkit-tts.user. */
    tts: {
      base: (env.YANDEX_TTS_BASE || 'https://tts.api.cloud.yandex.net').trim().replace(/\/$/, ''),
      female: env.YANDEX_TTS_VOICE_FEMALE || 'alena',
      femaleRole: env.YANDEX_TTS_ROLE_FEMALE ?? 'good',
      male: env.YANDEX_TTS_VOICE_MALE || 'filipp',
      maleRole: env.YANDEX_TTS_ROLE_MALE ?? '',
    },
  },

  /** Озвучка ответов голосового помощника (/v1/ai/tts). */
  tts: {
    /** Кто озвучивает: первый настроенный, у кого есть нужный голос. Запасных голосов нет. */
    providers: (env.TTS_PROVIDERS || 'openrouter,yandex').split(',').map((s) => s.trim().toLowerCase()).filter(Boolean),
    /** Сроки: вся фраза, начало новых попыток, первый звук, пауза между кусками звука. */
    attemptMs: int('TTS_ATTEMPT_MS', 30_000),
    deadlineMs: int('TTS_DEADLINE_MS', 10_000),
    firstMs: int('TTS_FIRST_MS', 4_000),
    idleMs: int('TTS_IDLE_MS', 5_000),
    /** Близнец: за столько мс нет первого звука (обычно он приходит через 0,15–0,4 с) — тот же запрос тем же голосом рядом. 0 — нет. */
    twinMs: Math.max(0, int('TTS_TWIN_MS', 1_200)),
    /** Отдавать звук по мере готовности (поле `stream` запроса); TTS_STREAM=0 — всем целиком. */
    stream: env.TTS_STREAM !== '0',
    /** Кэш готовых фраз на диске (DATA_DIR/tts-cache): не больше стольких МБ и дней, старые — первыми. */
    cacheMaxMB: int('TTS_CACHE_MAX_MB', 300),
    cacheDays: int('TTS_CACHE_DAYS', 30),
  },

  /** Optional direct picture engines (without OpenRouter). Addresses can point to a proxy abroad. */
  bfl: {
    apiKey: env.BFL_API_KEY || '',
    model: env.BFL_MODEL || 'flux-3-image',
    base: (env.BFL_BASE || 'https://api.bfl.ai/v1').trim().replace(/\/$/, ''),
    pollMs: int('BFL_POLL_MS', 1500),
  },
  openai: {
    apiKey: env.OPENAI_API_KEY || '',
    imageModel: env.OPENAI_IMAGE_MODEL || 'gpt-image-2.6-sunburst',
    base: (env.OPENAI_BASE || 'https://api.openai.com/v1').trim().replace(/\/$/, ''),
  },

  /** Daily limits per installation (X-Install-ID) and per IP address. */
  limits: {
    search: int('LIMIT_SEARCH', 200),
    chat: int('LIMIT_CHAT', 150),
    json: int('LIMIT_JSON', 25),
    vision: int('LIMIT_VISION', 40),
    imageEdit: int('LIMIT_IMAGE_EDIT', 24),
    /**
     * Кадры рендера по рецепту без оплаты (оплата выключена): одна функция рисует много кадров — живой 360° 6 граней
     * на точку съёмки, кино‑прогулка до 24 кадров на этаж, плюс перерисовки после проверки. Своя квота, чтобы дом
     * не упирался в 24 «визуализации» после пары точек. Повтор по ключу задачи (кэш 3 ч) квоту не тратит.
     */
    imageEditRecipe: int('LIMIT_IMAGE_EDIT_RECIPE', 240),
    photo3d: int('LIMIT_PHOTO3D', 6),
    walk: int('LIMIT_WALK', 10),
    enhance: int('LIMIT_ENHANCE', 40),
    finish: int('LIMIT_FINISH', 60),
    image: int('LIMIT_IMAGE', 15),
    smeta: int('LIMIT_SMETA', 12),
    /** «Считаем позиции…» перед сметой по документам: бесплатных оценок в день на установку (расход ИИ — наш, ≈ 0,3 ₽ за лист). */
    smetaQuote: int('LIMIT_SMETA_QUOTE', 30),
    /** Голосовой помощник: вопросов в день без оплаты (бесплатная квота и цена — как у помощника, см. billing.js). */
    assistant: int('LIMIT_ASSISTANT', 400),
    /**
     * Озвучка: фраз в день без вопроса («Секунду…», ролики, «Послушать»; с выключенной оплатой — все фразы). Голос самих
     * ответов входит в вопрос и сюда не идёт (answer-voice.js); кредиты не списываются, фраза из кэша лимит не тратит.
     */
    tts: int('LIMIT_TTS', 60),
    /** Перевод пожеланий к картинке на английский: часть рендера, вопросом Нике не считается. */
    prompt: int('LIMIT_PROMPT', 60),
    /** Озвучка — своя защита от зацикливания в минуту (фраза за фразой), не общий LIMIT_PER_MINUTE. */
    ttsPerMinute: int('LIMIT_TTS_PER_MINUTE', 60),
    /** Разбор деталей отделки по кадрам скана (короба, балки, плинтусы…): разборов в день без оплаты. */
    scanDetails: int('LIMIT_SCAN_DETAILS', 80),
    ipMultiplier: int('LIMIT_IP_MULTIPLIER', 4),
    /** Requests per minute per installation, all kinds together. */
    perMinute: int('LIMIT_PER_MINUTE', 20),
  },
  maxBodyBytes: int('MAX_BODY_MB', 16) * 1024 * 1024,
};

export const hasOpenRouter = () => Boolean(config.openrouter.apiKey && config.openrouter.models.length);
export const hasGigaChat = () => Boolean(config.gigachat.authKey);
export const hasYandex = () => Boolean(config.yandex.apiKey && config.yandex.folderId);
export const hasHermes = () => Boolean(config.hermes.apiKey);
export const hasHermesJson = () => Boolean(config.hermesJson.base && config.hermesJson.apiKey);
