# Сервер ИИ для приложения «АртСтрой»

Приложение больше не хранит ключи ИИ. Оно обращается только к этому серверу, а ключи OpenRouter / GigaChat / YandexGPT лежат в файле `.env` на сервере. Сервер ставит дневные лимиты на каждую установку приложения, поэтому чужие люди не смогут потратить ваш баланс.

Когда оплата выключена, кадры рендера по рецепту (живой 360°, кино‑прогулка, дом в 360° и остальные фото‑рендеры новых версий) считаются по своей дневной квоте `LIMIT_IMAGE_EDIT_RECIPE` (240 на установку), а не по `LIMIT_IMAGE_EDIT` (24): одна функция рисует десятки кадров. Повтор кадра по ключу задачи (кэш 3 ч) квоту не тратит. С оплатой кадр по рецепту никогда не стоит дороже цены, которую приложение показало заранее.

## Что умеет
| Запрос приложения | Что делает |
|---|---|
| `POST /v1/ai/chat` | СтройПомощник, перевод, ответы (с потоковой выдачей текста) |
| `POST /v1/ai/json` | Дизайн по планировке, счёт предметов по фото (JSON по схеме) |
| `POST /v1/ai/image-edit` | Фотореализм по точной 3D‑модели: `engine` — `auto` (движки по порядку, при сбое следующий) или id движка |
| `POST /v1/ai/image` | Картинка по описанию: те же движки, в резерве Kandinsky (GigaChat) или Alice AI ART (Яндекс) |
| `POST /v1/ai/assistant` | Голосовой помощник: живая фраза для озвучки + действия в приложении (только из присланных инструментов), что запомнить о человеке |
| `POST /v1/ai/tts` | Озвучка ответа помощника живым голосом: звук mp3 (`X-TTS-Provider` — кто озвучил), ошибка — JSON |
| `POST /v1/ai/scan-details` | Детали отделки по кадрам скана: короба, выступы, балки, перепады потолка, плинтусы, рейки, трубы, розетки… |
| `POST /v1/ai/smeta` | Смета по документам (чертежи, спецификации, Excel, перечень работ): `quote: true` — бесплатная оценка позиций и цены, потом `POST /v1/ai/smeta/{id}/start` |
| `GET /v1/ai/capabilities` | Что сейчас подключено (в т. ч. `assistant`, `tts`, `scanDetails`) + остаток лимитов |

Если первый ИИ недоступен, сервер сам отвечает через следующий (порядок — `AI_PROVIDERS`).

## Общий объект и ссылки: кто видит объект
Без ИИ и кредитов. Все запросы — с `X-Install-ID`; номера установок в ответах не бывают, у людей и ссылок — короткие метки.

| Запрос | Что делает |
|---|---|
| `POST /v1/objects` `{workspace, name?}` | Хозяин создаёт код (повторно — тот же код) |
| `GET /v1/objects/{код}` | Открыть объект по коду (первый раз — войти) |
| `PUT /v1/objects/{код}` `{baseVersion, workspace, name?}` | Отправить правки; версия устарела — `conflict: true` и текущий объект. Другой объект под этим кодом — 409 `other_object` |
| `GET /v1/objects/{код}/people` | Кто видит: метка, имя, хозяин ли, когда вошёл и был |
| `POST /v1/objects/{код}/name` `{name}` | Как меня подписать |
| `POST /v1/objects/{код}/remove` `{person}` | Хозяин закрывает доступ участнику; код меняется сам |
| `POST /v1/objects/{код}/code` | Хозяин меняет код; участники остаются |
| `POST /v1/objects/{код}/leave` | Хозяин — закрыть всем (объект с сервера удаляется), участник — выйти |
| `POST /v1/objects/leave-all` `{codes}` | Аккаунт удалён: закрыть свои объекты и ссылки, выйти из чужих без следа; `codes` — открытые на том телефоне |
| `GET /v1/share/links?object=&code=` | Живые ссылки объекта (`/s`, `/w`, `/m`, `/t`): для кого, до какого дня, открывали ли |
| `POST /v1/share/links/close` `{key}` или `{all: true}` + `object`, `code` | Закрыть раньше срока |

Ссылка узнаёт свой объект по заголовку `X-Object-ID` при создании. Прежний код после смены ведёт на новый — но только тех, кто уже участник.
Отказ приложение узнаёт по `code`: `removed` — хозяин закрыл доступ, `closed` — закрыл всем, `code_changed` — код сменили, `not_found` — нет такого объекта. Новый вид ссылки добавляется строкой в `KINDS` (`src/links.js`).

## OpenRouter: Claude, GPT и Gemini по одному ключу
Дизайн по планировке, счёт по фото и СтройПомощник лучше всего работают на сильной модели. Через OpenRouter сервер обращается к Claude Opus 5.5 (тот же Claude, что у Anthropic, по той же цене за токены; OpenRouter берёт 5,5 % при пополнении), а если он недоступен — сам переходит на GPT‑6.2 Astra и Gemini 4 Carbon.
1. openrouter.ai → Keys → создайте ключ, впишите в `.env`: `OPENROUTER_API_KEY=...`.
2. Модели и их порядок — `OPENROUTER_MODELS` (первая отвечает, остальные запасные). Названия — на openrouter.ai/models.
3. `docker compose up -d --force-recreate ai`, затем `https://ваш-домен/v1/ai/capabilities` (с заголовком `X-Install-ID`) — в `providers` должен быть `openrouter`.

Ответы для дизайна идут строго по JSON‑схеме приложения: OpenRouter отправляет запрос только тем провайдерам, которые эту схему соблюдают.

## Картинки: фотореализм по 3D‑модели
Тот же ключ OpenRouter даёт и модели картинок. По умолчанию первой отвечает Nano Banana Pro (`google/gemini-3-pro-image`), при её сбое — GPT Image 2.6 Sunburst, затем FLUX 3 (`OPENROUTER_IMAGE_MODELS`). Можно подключить и напрямую: `OPENAI_API_KEY` (GPT Image) и `BFL_API_KEY` (FLUX 3), порядок — `IMAGE_ENGINES`, адреса — `OPENAI_BASE` и `BFL_BASE` (например, через прокси за рубежом).
- `GET /v1/ai/capabilities` возвращает `imageEngines` — список движков с названиями; владелец в приложении может сравнить их на одном плане.
- Ориентир цены за кадр при 2K: Nano Banana Pro ≈ $0,13, FLUX 3 ≈ $0,10, GPT Image 2.6 Sunburst — по токенам, обычно дороже; Seedream 5.0 Pro (`bytedance-seed/seedream-5-0-pro`) ≈ $0,05, если добавить её в список.
- Картинки по описанию рисуют те же движки; без них — Kandinsky (GigaChat) или Alice AI ART (Яндекс, новый API картинок).

Оплата: по сообщениям пользователей, с мая 2026 года OpenRouter не принимает платежи с российских аккаунтов — нужна зарубежная карта или компания. Если сервер стоит в России и запросы к openrouter.ai не проходят, поставьте рядом прокси за рубежом или укажите в `OPENROUTER_BASE` другой шлюз с таким же API.

## Установка на VPS (Timeweb Cloud, Selectel, REG.RU — Ubuntu 22/24)
1. Купите VPS (1 vCPU, 1–2 ГБ RAM достаточно) и домен или поддомен, например `ai.sochi-art.com`. В DNS сделайте A‑запись домена на IP сервера.
2. Подключитесь по SSH и установите Docker:
   ```
   curl -fsSL https://get.docker.com | sh
   ```
3. Скопируйте папку `server` на VPS (например, `scp -r server root@IP:/opt/artstroy-ai`).
4. На сервере:
   ```
   cd /opt/artstroy-ai
   cp .env.example .env
   nano .env            # вставьте ключи
   nano Caddyfile       # замените ai.example.ru на свой домен
   docker compose up -d --build
   ```
5. Проверка: откройте `https://ваш-домен/health` — должно быть `{"ok":true}`.
6. В Xcode откройте `AIServer.plist` и впишите `https://ваш-домен` (и `APP_TOKEN`, если задали). Соберите приложение.

Логи: `docker compose logs -f ai`. Обновление: заменить файлы и `docker compose up -d --build`.

## Голосовой помощник, озвучка и детали скана

**`POST /v1/ai/assistant`** — приложение присылает `{text, history, memory, screen, tools, persona, language, requestKey?}` (до 1 000 знаков фразы, 12 реплик / 6 000 знаков разговора, 40 фактов / 3 000 знаков памяти, 4 000 знаков описания экрана, 90 инструментов / 14 000 знаков; больше — обрезается). Ответ: `{say, actions, remember, forget, expectReply, emotion}`. Помощник говорит как живой человек (короткие разговорные фразы, числа словами, без списков и эмодзи, род — по `persona.voice`, обращение — по `persona.address` и памяти), при неясной просьбе задаёт один уточняющий вопрос (`expectReply: true`), запоминает устойчивые факты о человеке (без чувствительных данных — сервер их ещё и отсеивает) и действует только через присланные инструменты: чужие имена и неописанные аргументы сервер отбрасывает, значения приводит к строке, числу или да/нет по типу из описания (`"number — …"`, `"int — …"`, `"bool — …"`). Модели — `OPENROUTER_ASSISTANT_MODELS` (по умолчанию — модели помощника `OPENROUTER_HELPER_MODELS`), размышление — `OPENROUTER_ASSISTANT_EFFORT` (по умолчанию `low`, общий `OPENROUTER_EFFORT` на помощника не действует), срок ответа — `ASSISTANT_TIMEOUT_MS` (20 с). Цена — одна на все вопросы (голосом, текстом, в «Помощи»): `BILLING_HELPER_FREE` (20) в день бесплатно, дальше 1 кредит за ответ; озвученный ответ — внутри вопроса. Без оплаты — `LIMIT_ASSISTANT` (400) в день. Сбой — JSON‑ошибка, приложение разбирает команду само.

**Без согласия не списываем.** Приложение присылает `maxCredits` — на сколько кредитов за этот ответ человек согласился (0 — ещё не спрашивали). Бесплатные кончились, а согласия нет — ответ 402 `{error, code: "ask_pay", price, balance}`, ничего не списано; после «да» приложение повторяет запрос с тем же `requestKey` и `maxCredits: 1`. Сборки без этого поля работают как раньше. Не хватает кредитов — 402 `{error, code: "no_credits", price, balance}`. Вместе с ответом (и в `/v1/billing/me`) приходит `question: {free, used, left, price, voice, balance}`. Фраза не к помощнику (`addressed: false`) вопросом не считается; второй круг (`parentKey`) — часть первого, повтор того же ключа отдаёт тот же ответ. То же у `/v1/ai/chat` с `tier: "helper"`. В остальных платных запросах `maxCredits` — цена, которую человек видел на кнопке: выходит дороже — тот же 402 `ask_pay` с настоящей ценой, ничего не списано.

**`POST /v1/ai/tts`** — `{text (до 700 знаков), voice: female|male, emotion?: neutral|good|sorry|excited, speed? (0,8–1,3), language}` → байты `audio/mpeg` (у моделей Gemini — `audio/wav`), заголовки `X-TTS-Provider` (`openrouter` / `yandex`) и `X-TTS-Cache` (`hit` / `miss`). Провайдеры по порядку `TTS_PROVIDERS` (`openrouter,yandex`):
- OpenRouter (`/audio/speech`, тот же ключ): модели `OPENROUTER_TTS_MODELS` по очереди — сначала разговорная модель ElevenLabs (живая интонация, русский; интонация `emotion` — тегом в тексте, `TTS_AUDIO_TAGS=0` — выключить), запасная — дешевле, с русскими голосами по языку. Голоса по умолчанию — женский и мужской на каждое семейство моделей; свои — `OPENROUTER_TTS_VOICE_FEMALE` / `OPENROUTER_TTS_VOICE_MALE` (через запятую `модель=голос` или `семейство=голос`, например `elevenlabs=matilda`). Ключ не подошёл или кончились деньги — остальные модели OpenRouter не пробуются, сразу следующий провайдер.
- Yandex SpeechKit (API v3, `utteranceSynthesis`, MP3): тот же `YANDEX_API_KEY` и `YANDEX_FOLDER_ID`; сервисному аккаунту нужна роль **`ai.speechkit-tts.user`**. Голоса: женский `alena` (роль `good`), мужской `filipp` — `YANDEX_TTS_VOICE_FEMALE`, `YANDEX_TTS_ROLE_FEMALE`, `YANDEX_TTS_VOICE_MALE`, `YANDEX_TTS_ROLE_MALE`, адрес — `YANDEX_TTS_BASE`. Английский — голос `john`; испанского и китайского у SpeechKit нет.

Готовый звук лежит в кэше `DATA_DIR/tts-cache` (ключ — sha256 от текста, голоса, интонации, скорости и языка, без провайдера и без установки): не больше `TTS_CACHE_MAX_MB` (300) и `TTS_CACHE_DAYS` (30 дней), давно не звучавшие фразы удаляются первыми. Кредиты за озвучку не списываются никогда: у каждого ответа есть запас знаков на голос (`ANSWER_VOICE_CHARS`, 2 400 на 10 минут), его фразы не идут ни в вопросы дня, ни в дневной лимит. Новая фраза без вопроса («Секунду…», ролики, «Послушать») тратит `LIMIT_TTS` (60 в день), у всех фраз — защита от зацикливания `LIMIT_TTS_PER_MINUTE` (60 в минуту), фраза из кэша лимитов не тратит. Расход пишется в `data/costs.log` (вид `tts`, по цене за знак — оценка). Срок попытки и всей озвучки — `TTS_ATTEMPT_MS` (9 с) и `TTS_DEADLINE_MS` (13 с): приложение ждёт 15 с и потом говорит голосом iPhone.

**`POST /v1/ai/scan-details`** — `{frames: [{id, image (base64 JPEG до 450 КБ), hint?}] (1–12), room: {name, ceilingHeight, walls}, language}` → `{items: [{frame, kind, title, note?, count, lengthM?, widthM?, heightM?, depthM?, box? [x0,y0,x1,y1] в долях кадра, confidence}]}`; `kind` — как `PlanFeature.Kind` в приложении (`box`, `protrusion`, `ledge`, `niche`, `beam`, `crossbar`, `ceilingLevel`, `ceilingBox`, `cornice`, `arch`, `transom`, `windowSill`, `step`, `podium`, `threshold`, `skirting`, `molding`, `rail`, `cornerProfile`, `panelJoint`, `tileLedge`, `pipe`, `riser`, `radiator`, `radiatorBox`, `vent`, `socket`, `lightSwitch`, `spotlight`, `lamp`, `curtainRail`, `pilasterTrim`, `other`). Отвечает обычная цепочка моделей зрения (`OPENROUTER_MODELS`, среднее размышление, строгая схема), срок — `SCAN_DETAILS_TIMEOUT_MS` (150 с). Цена — как у разбора фото (`vision`: по размеру задачи — число кадров и модель; в пакете — единица «разбор фото»); без оплаты — `LIMIT_SCAN_DETAILS` (80) в день — приложение шлёт кадры пачками по ходу скана, до 4 запросов на комнату. Кадры не сохраняются.

## Смета по документам: цена по позициям, а не по листам

На листе может быть 10 позиций, а может быть 100, поэтому новые сборки платят за содержание документов, а не за число листов.

1. **`POST /v1/ai/smeta`** с `quote: true` (и теми же `{title, city, docs, text, options}`) — ничего не списывается. Сервер сортирует листы: таблицы с текстовым слоем, Excel и перечни считаются по строкам бесплатно; титул, содержание и ведомость чертежей узнаются по тексту; остальные листы — дешёвая модель зрения `SMETA_TRIAGE_MODEL` (Haiku 5.5, по `SMETA_TRIAGE_PAGES` = 4 листа за вызов, ≈ $0,0004 за лист — за счёт сервера). Ответ — задание в состоянии `quote`; `GET /v1/ai/smeta/{id}` или `…/wait` возвращает `quoted` с `quote: {positions, pages, usefulPages, skippedPages, drawingPages, tablePages, sheets, credits, max, minutes, pack?}`: `credits` — «около», `max` — «не больше» (≈ +30 %), `pack.credits` — доплата кредитами, если смету покрывает пакет. Оценок в день — `LIMIT_SMETA_QUOTE` (30). Документы ждут «Запустить» 24 часа (`DATA_DIR/smeta-inputs`), повторно их не присылают.
2. **`POST /v1/ai/smeta/{id}/start`** — списывается оценка (`units: {v2, credits, cap: max, pages: листы с объёмами, sheets, positions}`), смета идёт с уже отсортированными листами. Итог — по факту с наценкой +100 %: дешевле — разница возвращается, дороже — доплата только до `max`. Повтор запроса не списывает второй раз. Пакет «до 10 листов» считает только листы с объёмами (текст — каждые 6 000 знаков); листы сверх пакета — их долей цены этой сметы.
3. Старые сборки (без `quote`) — как раньше: цена по листам, задание стартует сразу, но считает тот же новый конвейер (сортировка листов — внутри платного задания).

Конвейер: листы без объёмов не читаются; чертежи — один сильный чтец `SMETA_READER_MODELS[0]` (Gemini 4 Carbon, `SMETA_READER_EFFORT` high, сканы таблиц — `SMETA_TABLE_EFFORT` medium) по 2 листа; второй, независимый чтец `SMETA_READER_MODELS[1]` (GPT‑6.2 Sol) — только спорные листы (`SMETA_SECOND_READ`: `doubtful` — где размер принят, оценён или чтение не удалось; `all` — каждый лист; `off`); таблицы с текстовым слоем, Excel и перечни — текстом `SMETA_TEXT_MODEL` (Sonnet 5.5, `SMETA_TEXT_EFFORT` low, до `SMETA_TEXT_ROWS` = 120 строк за вызов). Главный сметчик (`SMETA_MERGE_MODEL` Opus с чертежами, `SMETA_MERGE_TEXT_MODEL` без них) получает компактную таблицу «чтение A / чтение B» и возвращает только правки (дубли, объёмы, лишние строки) — код применяет их сам. Нормы расхода по работе хранятся `SMETA_NORMS_DAYS` (60) дней в `DATA_DIR/smeta-norms.json`. Цены рынка — `SMETA_PRICE_MODEL` с веб‑поиском (кэш 7 дней, не найденные пачкой — повтор парами); техника и рейсы — один раз после аудита. Ценовой аудитор смотрит только строки, отмеченные правилами (нет цены или ссылки, разброс больше чем втрое, цена в 10 раз от соседних строк той же единицы, кг/т), и крупнейшие строки до 80 % суммы (не больше `SMETA_VERIFY_TOP` = 60). Расход каждой сметы и оценка до запуска пишутся в `data/costs.log` (`kind: smeta`, `est` — оценка, `usd` — факт; `kind: smetaQuote` — сортировка листов): по ним уточняются константы `SMETA_USD` в `src/pricing.js`.

## Ключи
- **GigaChat**: developers.sber.ru → проект GigaChat API → «Ключ авторизации» (Authorization key). Для ИП/компании выберите scope `GIGACHAT_API_B2B` или `GIGACHAT_API_CORP`.
- **YandexGPT**: console.yandex.cloud → каталог (его ID = `YANDEX_FOLDER_ID`) → сервисный аккаунт с ролями `ai.languageModels.user` и `ai.imageGeneration.user` (для озвучки помощника через SpeechKit — ещё `ai.speechkit-tts.user`) → «Создать API‑ключ».

## Проверка кода
`npm test` — тесты с имитацией OpenRouter, GigaChat и Yandex (без реальных ключей).

## hh.ru: заявки → вакансии, отклики и чат в приложении
1. В `.env` заполните блок hh.ru: `HH_CLIENT_ID`, `HH_CLIENT_SECRET` (из dev.hh.ru), `HH_ADMIN_KEY` (любой длинный пароль), `PUBLIC_URL`.
2. `HH_REDIRECT_URI` должен совпадать с Redirect URI в dev.hh.ru: `https://pastura.2-26-100-30.sslip.io/v1/auth/hh/callback`. Значит запросы `/v1/auth/hh/*` и `/v1/hh/*` на этом домене должны попадать в этот сервер (см. ниже).
3. Подключение аккаунта (один раз): откройте в браузере `https://ваш-домен/v1/auth/hh/start?key=HH_ADMIN_KEY`, войдите на hh.ru как работодатель «АртСтрой» и разрешите доступ.
4. Проверка: `https://ваш-домен/v1/hh/status?key=HH_ADMIN_KEY` — покажет аккаунт и доступные публикации.

Как работает: клиент создаёт заявку в приложении → сервер публикует вакансию «проектная работа» на hh.ru (только бесплатной публикацией, если не задано `HH_PUBLICATION=any`; не больше `HH_MAX_PER_DAY` в день) → отклики и чат с соискателями видны в заявке в приложении. Контакты, фото и возраст соискателей в приложение не передаются.

hh.ru требует, чтобы сервер работал в России.

### Если на домене уже работает другой сервер
Caddy (маршруты hh и ИИ — сюда, всё остальное — в старый сервер на порту 3000, замените на свой):
```
pastura.2-26-100-30.sslip.io {
	@new path /v1/ai/* /v1/hh/* /v1/auth/hh/* /v1/avito/* /v1/auth/avito/* /v1/market/*
	reverse_proxy @new 127.0.0.1:8080 { flush_interval -1 }
	reverse_proxy 127.0.0.1:3000
}
```
nginx:
```
location ~ ^/v1/(ai|hh|avito|market|auth/hh|auth/avito)/ { proxy_pass http://127.0.0.1:8080; proxy_buffering off; proxy_read_timeout 300s; client_max_body_size 40m; }
```
`client_max_body_size 40m` обязателен: рендер по рецепту (все фото‑рендеры приложения) везёт кадр и до 8 образцов, а сервер принимает у `/v1/ai/image-edit` до 32 МБ. С прежними 20m nginx отвечает 413 до сервера, и приложение показывает точный 3D‑кадр вместо рендера.

Сервер, установленный раньше (в блоке `# artstroy-new` стоит `client_max_body_size 20m`), обновляется одной командой — повторный `bash install.sh` делает то же самое:
```
sudo sed -i '/# artstroy-new/,/}/ s/client_max_body_size [0-9]*m;/client_max_body_size 40m;/' "$(grep -rl artstroy-new /etc/nginx/sites-enabled /etc/nginx/conf.d | head -1)" && sudo nginx -t && sudo systemctl reload nginx
```
Caddy предела на тело запроса по умолчанию не ставит — для него ничего менять не нужно.

## Avito: заявки → вакансии Avito Работа, отклики и чат в приложении
1. В приложении Avito (developers.avito.ru) укажите Redirect URL `https://ваш-домен/v1/auth/avito/callback`.
2. В `.env` впишите `AVITO_CLIENT_ID` и `AVITO_CLIENT_SECRET`, затем `docker compose up -d --force-recreate ai`.
3. Подключение (ключ администратора тот же, что для hh.ru): `https://ваш-домен/v1/auth/avito/start?key=HH_ADMIN_KEY`.
4. Проверка: `https://ваш-домен/v1/avito/status?key=HH_ADMIN_KEY`.

Вакансии публикуются только из купленного пакета размещений Avito Работа (`AVITO_BILLING=package`). Для Messenger API у Avito может требоваться тариф для бизнеса.

## Рыночные цены по городам
Приложение запрашивает `GET /v1/market/price-book?city=&region=&lat=&lon=`. Сервер ищет прайс города, затем региона, затем ближайшего города в радиусе 300 км, затем общий по России (`scope: national`). Если ничего не нашлось, возвращается 404, и приложение считает по базовым ориентирам с пометкой.

Как собрать прайс города:
1. Создайте `market-observations/<город>.csv`. В первых строках опишите место: `# city=Сочи`, `# region=Краснодарский край`, `# lat=43.585`, `# lon=39.723`.
2. Дальше строка заголовка и сами предложения: `code,kind,price,source,url,date`. `code` берётся из `market-prices/_lines.template`, `kind` — `material` или `labor`, цена указывается за единицу строки.
3. Выполните `node scripts/build-price-book.js market-observations/<город>.csv`. Получится `market-prices/<город>.json`: медиана, диапазон P25–P75, число предложений. Выбросы отсекаются по межквартильному размаху, дубли одной ссылки и предложения старше 120 дней не учитываются.

## Подрядчики-партнёры
После смет и в «Вызвать мастера» приложение показывает до трёх партнёров города (если в городе никого нет, то партнёров региона): `GET /v1/partners?city=&region=&category=&trade=`.
Категории: `house`, `gazebo`, `metal` (полные сметы), `foundation`, `walls`, `roof`, `finishing`, `outdoor` (калькуляторы), `windows`, `doors` (окна и двери проекта) или `all`. «Вызвать мастера» берёт категорию по специальности.
`trade` необязателен: специальность из приложения (`tiler`, `electrician`, `plumber`, `windows`… — `Trade` в `Markaryan/Core/Craftsmen.swift`). Партнёр без `trades` подходит под любую специальность.
Сначала идут партнёры с большим `priority`, при равном приоритете порядок случайный.

Список партнёров задаётся целиком (ключ — `PARTNERS_ADMIN_KEY` в `.env`):
```
curl -X PUT https://ваш-домен/v1/admin/partners -H "x-admin-key: КЛЮЧ" -d '{"partners":[
 {"id":"beton-yug","name":"Бетон-Юг","description":"Фундаменты и монолит","cities":["Сочи"],"regions":["Краснодарский край"],
  "categories":["house","foundation"],"trades":["concrete","mason"],
  "phone":"+7 900 000-00-00","telegram":"beton_yug","whatsapp":"79000000000","site":"beton-yug.ru",
  "rating":4.8,"ratingSource":"Яндекс Карты","priority":1,
  "paid":true,"advertiser":"ООО «Бетон-Юг»","inn":"<ИНН рекламодателя>","erid":"<erid из ОРД>"},
 {"id":"plitka-petrov","name":"Плиточник Пётр","cities":["Сочи"],"categories":["finishing"],"trades":["tiler"],
  "phone":"+7 900 000-00-01","paid":false}]}'
```
Поля:
- `id` (строчная латиница, цифры, дефис, 2–40 знаков) и `name` обязательны, плюс хотя бы одно из `cities` или `regions`. `active: false` скрывает партнёра без удаления.
- `paid` — `true` или `false`, по умолчанию `true`. Платное размещение — это реклама (38‑ФЗ «О рекламе», ст. 18.1): нужны `advertiser` и `erid` — токен, который выдаёт ОРД (оператор рекламных данных). Вместо `<erid из ОРД>` впишите настоящий токен: без `advertiser` или с пустым `erid` сервер не примет список, а платный партнёр без erid не показывается. В карточке приложение пишет «Реклама», рекламодателя, его ИНН (`inn`) и erid.
- `paid: false` — бесплатная запись (своя проверенная бригада), без пометки «Реклама»; `advertiser` и `erid` не нужны.
- `phone` — «Позвонить» и SMS; `telegram` — имя (`beton_yug`, `@beton_yug`) или ссылка `t.me/…`; `whatsapp` — номер, в приложении это запасной способ с пометкой «может не открыться»; `site` — адрес сайта.
- `rating` показывается только вместе с `ratingSource` — откуда оценка («Яндекс Карты», «2ГИС»). Без источника звезды нет.
- `categories` и `trades` — пустые или отсутствуют, значит «подходит под всё»; `all` в списке — то же самое.

`GET /v1/admin/partners` с тем же ключом возвращает список и статистику по дням. Приложение присылает события `POST /v1/partners/<id>/events` с `{"type":"…"}`: `view` — показ карточки, `click_phone` — «Позвонить», `click_sms` — SMS, `click_telegram` — Telegram, `click_whatsapp` — WhatsApp, `click_site` — «Сайт».

## Подарок разработчикам
Разработчики и тестировщики получают разовый подарок кредитов — при открытии приложения (`GET /v1/billing/me`),
один раз на установку за каждую раздачу. В истории кредитов — «Подарок разработчикам».
Кому дарим:
- номер установки (заголовок `X-Install-ID`, он же в журнале `data/billing-ledger.log`) или номер аккаунта `SP-XXXX-XXXX`
  (виден в приложении на экране кредитов) есть в `DEV_INSTALL_IDS` (через запятую) — так получают сборки из Xcode;
- по умолчанию (`DEV_GIFT=on`) ещё и сборки TestFlight: приложение присылает подписанную Apple AppTransaction (`X-App-Transaction`),
  сервер проверяет подпись Apple, наше приложение и среду Sandbox, плюс нужна действующая сессия App Attest.
  Одна AppTransaction (Apple ID тестировщика) — один подарок за раздачу, не больше `DEV_GIFT_PER_IP` с адреса и
  `DEV_GIFT_MAX` всего. Заголовку `X-App-Channel` не верим: его переписывает любой прокси на телефоне покупателя App Store.

Настройки в `.env` (или `/etc/artstroy-ai.env`), после правки — перезапуск сервера:
- `DEV_GIFT` — `on` (по умолчанию: список и TestFlight), `list` — только по списку, `off` — выключить;
- `DEV_INSTALL_IDS` — номера установок или аккаунтов через запятую;
- `DEV_GIFT_CREDITS` — сколько кредитов (по умолчанию 1000);
- `DEV_GIFT_REF` — метка раздачи (по умолчанию `testers-1000-2026-12`); новая метка, например `testers-1000-2027-01`, — ещё по подарку всем разработчикам;
- `DEV_GIFT_MAX` (200) и `DEV_GIFT_PER_IP` (5) — лимиты подарков TestFlight на раздачу и на адрес (на список не действуют).
- `FREE_REDRAWS` (on) — перерисовки кадра после проверки геометрии на iPhone (ключ «…:a2», «…:a3» после оплаченного
  «…:a1») за счёт сервера: цена рендера на экране — только кадры. Цена кадра — по обычной инструкции (≈ 6 000 знаков,
  3 образца): Nano Banana Pro 2K — 4 кредита. `FREE_REDRAWS_PER_DAY` (20) — потолок бесплатных перерисовок на установку.

## Еженедельное обновление цен
Раз в неделю (вторник, 05:00 МСК) таймер `artstroy-prices.timer` запускает `scripts/collect-prices.mjs`:
1. Список городов: все файлы `market-observations/*.csv` и до двух новых городов (`NEW_CITIES_PER_DAY`), из которых чаще всего просили цены, а прайса ещё не было. Сервер пишет такие запросы в `data/requested-cities.json`.
2. По каждому городу Claude (`claude -p`, только веб-поиск, модель `COLLECT_MODEL`, по умолчанию sonnet) ищет текущие предложения по позициям сметы и отвечает строками CSV.
3. Каждая строка проверяется: известный код, тип material/labor, число, ссылка, без повтора за день. Подходящие строки дописываются с сегодняшней датой.
4. Прайс пересобирается по последним `MAX_AGE_DAYS` дням (по умолчанию 30): медиана, вилка P25–P75, отсев выбросов. Сервер подхватывает новый файл в течение минуты, приложение — при следующем открытии.

Журнал: `data/collect.log`. Запустить вручную: `systemctl start artstroy-prices`. Один город: `node scripts/collect-prices.mjs sochi`.
Авито в сборе не участвует: он закрыт для автоматического поиска.

## Подключение на сервере без Docker
```
cp -r server /opt/artstroy-ai && mkdir -p /opt/artstroy-ai/data
printf 'PORT=3200\nDATA_DIR=/opt/artstroy-ai/data\nPARTNERS_ADMIN_KEY=%s\n' "$(openssl rand -base64 24)" > /etc/artstroy-ai.env && chmod 600 /etc/artstroy-ai.env
cp /opt/artstroy-ai/deploy/artstroy-*.service /opt/artstroy-ai/deploy/artstroy-prices.timer /etc/systemd/system/
cp /opt/artstroy-ai/deploy/artstroy-ai.caddy /etc/caddy/sites/   # заменить домен
systemctl daemon-reload && systemctl enable --now artstroy-ai artstroy-prices.timer && systemctl reload caddy
```
В приложении впишите домен в `AIServer.plist` → `MARKET_SERVER_URL`.
