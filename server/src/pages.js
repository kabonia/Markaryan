// Публичные страницы для App Store: политика конфиденциальности и поддержка (русский и английский).
// Обращение с формы поддержки уходит менеджеру так же, как из приложения (support.js → Telegram).

const esc = (s) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

/** Язык страницы: ?lang=en|ru, иначе по Accept-Language (по умолчанию русский). */
export function language(req, url) {
  const asked = url.searchParams.get('lang');
  if (asked === 'en' || asked === 'ru') return asked;
  return /^\s*ru/i.test(String(req.headers['accept-language'] || 'ru')) ? 'ru' : 'en';
}

function layout(lang, title, body) {
  const other = lang === 'ru' ? 'en' : 'ru';
  return `<!doctype html><html lang="${lang}"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(title)}</title>
<style>
body{font:16px/1.55 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;margin:0;background:#f6f2ea;color:#1f2a25}
main{max-width:760px;margin:0 auto;padding:28px 20px 60px}
h1{font-family:Georgia,serif;font-size:28px;margin:.2em 0 .6em;color:#163d31}
h2{font-size:18px;margin:1.6em 0 .4em;color:#163d31}
a{color:#0f6b52}.muted{color:#5d6b64;font-size:14px}
.lang{float:right;font-size:14px}
textarea,input{width:100%;box-sizing:border-box;font:inherit;padding:10px;border:1px solid #cfc6b6;border-radius:10px;background:#fff}
button{font:inherit;font-weight:600;padding:12px 18px;border:0;border-radius:12px;background:#163d31;color:#f3d892;margin-top:10px}
.card{background:#fff;border-radius:16px;padding:16px 18px;margin:14px 0;box-shadow:0 1px 3px rgba(0,0,0,.06)}
.err{color:#a3261d}
</style>
<main><a class="lang" href="?lang=${other}">${other === 'en' ? 'English' : 'Русский'}</a>${body}</main></html>`;
}

// MARK: Политика конфиденциальности

const PRIVACY = {
  ru: {
    title: 'Политика конфиденциальности СтройПлан 3D',
    updated: 'Действует с 22 декабря 2026 г.',
    sections: [
      ['Коротко', 'Ваши проекты, сметы, сканы, фото и 3D‑модели хранятся на вашем iPhone. На сервер уходит только то, что нужно для функции, которую вы сами запустили (вопрос ИИ, фотореалистичная картинка, смета по документам, обмер дома). Мы не продаём данные. Платные размещения подрядчиков в приложении помечены «Реклама» (см. «Подрядчики и реклама»).'],
      ['Что остаётся только на iPhone', 'Расчёты, сметы, объекты, планы комнат, сканы, фото‑дневник, 3D‑модели и их правка — пока вы сами не отправите что‑то по ссылке или в тендер (см. ниже). Примерка отделки и правка 3D‑моделей считаются на самом iPhone — фото для них никуда не отправляются. Кино‑прогулка собирается на iPhone, но её опорные кадры по 3D‑модели рисуют сторонние ИИ‑сервисы через наш сервер (см. следующий раздел). Удаление приложения удаляет эти данные.'],
      ['Что уходит на сервер и зачем', 'Текст запроса и выбранные вами фото, кадры 3D‑модели или документы — когда вы просите ИИ ответить, нарисовать фотореалистичный кадр или опорные кадры кино‑прогулки, составить смету или обработать 3D‑обмер дома. Сервер передаёт их поставщику модели ИИ только для ответа. Готовые кадры рендера и кино‑прогулки сервер хранит около 3 часов, чтобы повтор после обрыва связи не рисовался и не списывался заново. Документы для сметы удаляются, как только смета посчитана (если её не запустили — через сутки), промежуточный разбор — через 7 дней, готовая смета — через 14 дней. Пакет 3D‑обмера дома удаляется через 7 дней после готовности, неудачный скан — через 14 дней, брошенная загрузка — через 3 дня, а 3D‑модель дома хранится, пока вы не удалите скан. Если вы сами делитесь ссылкой на 3D‑модель, модель и её снимок хранятся 30 дней, а кадры кино‑прогулки — 60 дней; их видит тот, у кого есть ссылка. Если вы нажимаете «Ссылка для подрядчика», сервер 30 дней хранит сводку и показывает её любому, у кого есть ссылка: для объекта — название, адрес (если указан), комнаты и площади, материалы, бюджет, название и телефон вашей компании (если указаны) и до 4 картинок (визуализации и планы комнат); для сметы по документам — название, город, площадь и работы с объёмами, без цен.'],
      ['Совместный доступ к объекту', 'Если вы включаете совместный доступ, копия объекта без фото и файлов смет (комнаты, бюджет и траты, сумма и дата последней сметы, работы и замечания, задачи, журнал, график платежей) хранится на сервере и видна тем, у кого есть код объекта. Из команды объекта в неё попадают только участники с отметкой «Видно участникам объекта» — имя, роль, телефон и Telegram; заметки и остальные участники остаются на iPhone. Участники видят имя друг друга (его вписывает сам человек, по желанию), когда он вошёл и когда заходил последний раз. Хозяин объекта может закрыть доступ любому участнику и сменить код. Когда хозяин выключает доступ, копия на сервере удаляется.'],
      ['Ссылки', 'Сервер помнит, с какой установки сделана ссылка, о каком она объекте и для кого, и считает, сколько раз её открывали и когда последний раз — без данных о том, кто открыл. Это видят хозяин и участники объекта в «Кто видит объект»; там же любую ссылку можно закрыть раньше срока — её содержимое сразу удаляется с сервера. У запроса цен закрывается страница, полученные предложения остаются у вас.'],
      ['Ссылка мастеру', 'Если вы отправляете мастеру ссылку, он видит в браузере название объекта, своё имя, свои работы, задачи и замечания с фото, размеры комнат и материалы — без сумм и без чужих данных. Фото и сообщения, которые мастер пришлёт по этой ссылке, видите вы и тот, у кого она есть: приложение забирает их на iPhone, и через 7 дней после этого фото удаляются с нашего сервера. Когда вы закрываете ссылку, всё, что с ней связано, удаляется сразу; если 60 дней не открывать приложение, ссылка закроется сама. Мастер не регистрируется, а место съёмки и другие пометки телефона мы из фото убираем.'],
      ['Тендеры', 'Если вы создаёте тендер, сервер хранит его название, город, описание и строки сметы (работы, объёмы и рыночные цены; рыночные цены подрядчикам не показываем) вместе с номером установки, пока вы не попросите удалить их через поддержку; страницу тендера видит любой, у кого есть ссылка. Подрядчики оставляют в предложении имя, компанию, телефон, цены, сроки и комментарий — их видите вы. Итог приёмки (город, дата, сколько проверок в норме; без фото, адресов и имён) идёт в рейтинг подрядчика, а на его открытую страницу — только если вы отметили это при отправке.'],
      ['Подрядчики и реклама', 'После расчётов и в «Вызвать мастера» приложение может показать подрядчиков вашего города; платные размещения помечены «Реклама», указаны рекламодатель и erid. Для подбора приложение отправляет на сервер город и регион (и координаты, округлённые примерно до 1 км, если вы разрешили геолокацию); сервер хранит только обезличенные счётчики показов и нажатий по каждому подрядчику, без номера установки.'],
      ['Голосовой помощник', 'Когда вы говорите или пишете помощнику (в приложении или через Siri), текст вашей фразы (речь распознаёт служба Apple: с интернетом звук может уходить на серверы Apple, без интернета — распознаёт сам iPhone), несколько последних реплик разговора, то, что помощник запомнил о вас (например, имя, как к вам обращаться, тип объекта и вкусы — без чувствительных данных), описание открытого экрана и краткая сводка ваших объектов (названия, тип, город, площадь, бюджет и траты по статьям, задачи со сроками, этапы, планы и комнаты, последние расчёты и запись дневника, роли команды — без адреса объекта, имён и контактов) уходят на наш сервер, а он передаёт их поставщику модели ИИ только для ответа. Сервер эти тексты не хранит. Память помощника хранится на iPhone: попросите помощника что‑то забыть — и он забудет.'],
      ['Озвучка ответов помощника', 'Чтобы помощник говорил живым голосом, текст его ответа (не ваш голос и не ваши слова) озвучивается через OpenRouter (ElevenLabs, Microsoft) или Яндекс SpeechKit. Готовый звук ответов помощника (по предложениям) сервер хранит в кэше без привязки к вашей установке, чтобы не озвучивать одно и то же заново; фраза удаляется, если её не воспроизводили 30 дней, или раньше, когда кэш переполнен. В ответе может быть то, что помощник о вас знает, например имя. Больше ничего от помощника и озвучки на сервере не остаётся.'],
      ['Детали отделки по скану', 'Если вы включили разбор мелких деталей ИИ (короба, балки, плинтусы, трубы, розетки и т. п.), до 16 кадров каждой комнаты из скана уходят на сервер и к поставщику модели ИИ для разбора. Кадры не сохраняются: после ответа их нет на сервере.'],
      ['Поставщики ИИ', 'Запросы обрабатывают модели через OpenRouter (Anthropic Claude, Google Gemini, OpenAI GPT, DeepSeek, ByteDance Seedream, Black Forest Labs FLUX), а также GigaChat (Сбер) и Яндекс (YandexGPT, YandexART). Ответы помощника в чате и в «СтройПомощнике», перевод ваших пожеланий к дизайну, рендеру и правке плана на английский и разбор текста документов для сметы может готовить наш ИИ‑агент на модели DeepSeek (Китай), он умеет искать в интернете; поиск цен в интернете — через OpenRouter: встроенный веб‑поиск Anthropic (рыночные цены обычной сметы; если он недоступен — Exa) и Exa (США, сметы по документам), а если недоступен OpenRouter, рыночные цены может искать наш ИИ‑агент; озвучку — ElevenLabs и Microsoft через OpenRouter и Яндекс SpeechKit. Номер вашей установки мы им не передаём. Из текста документов для сметы телефоны, почту, паспортные данные, СНИЛС, номера счетов и карт мы перед отправкой заменяем пометками; на изображениях страниц, на фото и в тексте, который вы пишете сами, они остаются видны модели. GigaChat получает фото файлами в своё хранилище.'],
      ['Согласие на обработку ИИ', 'Перед первой отправкой фото, документов, планов, текста запроса или голосовой команды сторонним ИИ‑сервисам приложение спрашивает согласие и называет, что и кому уходит. Без согласия не работают чат с ИИ, дизайн и рендер, распознавание фото, планов и документов, смета по документам и 3D‑обмер дома, а голосовой помощник понимает только простые команды; калькуляторы, обычные сметы и проекты работают как обычно. Рыночные цены для обычной сметы ИИ ищет и без согласия: он получает только названия и количество работ и материалов и город. Отозвать согласие: Профиль → Голосовой помощник → Конфиденциальность. Ваш ответ хранится на iPhone. Сервер ведёт только счётчик ответов по дням; номер установки он не сохраняет — только его хэш, чтобы не посчитать один ответ дважды.'],
      ['Идентификатор установки', 'Приложение создаёт случайный номер установки. По нему сервер считает дневные лимиты, баланс кредитов и покупки, хранит ваши сметы по документам, сканы дома, тендеры и совместные объекты и отвечает в поддержке. Сам номер не содержит ваших данных, но контакт, который вы оставили в обращении, и данные, которые вы сами внесли в эти разделы, хранятся вместе с ним.'],
      ['Местоположение', 'Только с вашего разрешения: чтобы определить город для рыночных цен и подрядчиков, найти участок по кадастру и посчитать выработку солнечных панелей. Для цен и подбора подрядчиков на сервер уходят название города и координаты, округлённые примерно до 1 км (если город выбран вручную — координаты самого города, а не ваши). Если для города ещё нет цен, сервер запоминает город и эти координаты, чтобы добавить его в сбор цен; в статистике спроса на сметы дома и навесов место хранится с точностью около 10 км. Для 3D‑обмера дома и участка — точка съёмки (она нужна, чтобы найти участок на карте); она хранится вместе со сканом и удаляется вместе с ним. Для расчёта выработки солнечных панелей приложение отправляет на сервер точку дома, а сервер передаёт её, округлив примерно до 1 км, сервису PVGIS Объединённого исследовательского центра ЕС — без номера установки; округлённую точку сервер держит в кэше результатов.'],
      ['Камера и микрофон', 'Камера — для сканов, замеров и съёмки; микрофон и распознавание речи — для голосовых команд. Записи не сохраняются на сервере.'],
      ['Технические события', 'Анонимные события (открытие экранов, ошибки) помогают исправлять проблемы и не содержат личных данных. Подлинность приложения проверяет Apple (App Attest), ключ хранится на iPhone.'],
      ['Оплата', 'Покупки — через Apple (App Store) или ЮKassa на сайте. Полный номер карты мы не получаем. Сервер хранит номер установки, кредиты, чеки покупок и журнал операций (для смет по документам — с их названиями). Почту для чека получает ЮKassa; у нас она хранится, только если вы включили автопродление, — вместе с типом и последними 4 цифрами карты.'],
      ['Поддержка', 'Сообщения и фото, которые вы отправляете в поддержку, хранятся на нашем сервере и их видит менеджер, чтобы помочь вам. В Telegram менеджеру приходит только уведомление с номером обращения и названием экрана. Обращения хранятся, пока нужны для ответа.'],
      ['Удаление данных', 'Напишите в поддержку (в приложении: Профиль → Поддержка, или на странице поддержки) — удалим баланс, обращения и всё, что сервер хранит по вашей установке.'],
      ['Дети', 'Приложение не предназначено для детей младше 13 лет, и мы сознательно не собираем их данные.'],
      ['Изменения', 'Если политика изменится, новая версия появится на этой странице с новой датой.'],
    ],
    contact: 'Вопросы о данных — на странице поддержки:',
  },
  en: {
    title: 'BuildPlan 3D Privacy Policy',
    updated: 'Effective December 22, 2026.',
    sections: [
      ['In short', 'Your projects, estimates, scans, photos and 3D models stay on your iPhone. Only what a feature you start needs is sent to the server (an AI question, a photoreal image, an estimate from documents, a house measurement). We do not sell data. Paid contractor placements in the app are labeled «Ad» (see «Contractors and ads»).'],
      ['What stays on your iPhone', 'Calculations, estimates, projects, room plans, scans, the photo diary, 3D models and their edits — unless you share something by link or in a tender yourself (see below). Finish try-on and 3D model editing run on the iPhone itself — their photos are never uploaded. The cinematic walkthrough is assembled on the iPhone, but its key frames are drawn from the 3D model by third-party AI services via our server (see the next section). Deleting the app deletes this data.'],
      ['What is sent to the server and why', 'Your request text and the photos, 3D model frames or documents you choose — when you ask the AI to answer, draw a photoreal frame or the key frames of a cinematic walkthrough, make an estimate or process a house measurement. The server passes them to an AI model provider only to produce the answer. Ready render and walkthrough frames are kept for about 3 hours so that a retry after a dropped connection is not drawn or charged again. Estimate documents are deleted as soon as the estimate is calculated (after 24 hours if it was never started), intermediate readings after 7 days and the finished estimate after 14 days. The house scan package is deleted 7 days after it is ready, a failed scan after 14 days and an abandoned upload after 3 days; the house 3D model is kept until you delete the scan. If you share a link to a 3D model, the model and its snapshot are kept for 30 days, and walkthrough frames for 60 days; anyone with the link can see them. If you tap «Link for a contractor», the server keeps a summary for 30 days and shows it to anyone with the link: for a project — its name, address (if set), rooms and areas, materials, budget, your company name and phone (if set) and up to 4 pictures (renders and room plans); for an estimate from documents — its name, city, area and the works with quantities, without prices.'],
      ['Shared project access', 'If you turn on shared access, a copy of the project without photos and estimate files (rooms, budget and expenses, the total and date of the latest estimate, works and issues, tasks, journal, payment schedule) is stored on the server and visible to anyone with the project code. From the project team it includes only members marked «Visible to project members» — name, role, phone and Telegram; notes and other members stay on the iPhone. Members see each other\'s name (each person enters it themselves, optionally), when they joined and when they last opened the project. The project owner can close access for any member and change the code. When the owner turns sharing off, the server copy is deleted.'],
      ['Links', 'The server remembers which installation created a link, which project it is about and who it is for, and counts how many times it was opened and when it was last opened — without any data about who opened it. The project owner and members see this in “Who can see the project”, where any link can be closed early — its contents are then deleted from the server at once. For a price request, the page is closed and the bids you have received stay with you.'],
      ['Link for a worker', 'If you send a worker a link, they see in the browser the project name, their own name, their jobs, tasks and issues with photos, room sizes and materials — no amounts and no data about other people. The photos and messages the worker sends through this link are seen by you and by anyone who has the link: the app takes them to your iPhone, and 7 days after that the photos are deleted from our server. When you close the link, everything related to it is deleted at once; if the app is not opened for 60 days, the link closes by itself. The worker does not register, and we remove the location and other phone marks from the photos.'],
      ['Tenders', 'If you create a tender, the server keeps its title, city, description and estimate lines (works, quantities and market prices; contractors do not see the market prices) with your installation ID until you ask support to delete them; anyone with the link can see the tender page. Contractors leave their name, company, phone, prices, timing and a comment in a bid, which you see. The acceptance result (city, date, how many checks passed; no photos, addresses or names) goes into the contractor\'s rating, and onto their public page only if you ticked that option when sending it.'],
      ['Contractors and ads', 'After estimates and in «Call a tradesman» the app may show contractors in your city; paid placements are labeled «Ad» with the advertiser and its erid. To pick them the app sends the server your city and region (and coordinates rounded to about 1 km if you allowed location); the server keeps only anonymous counts of views and taps per contractor, without your installation ID.'],
      ['Voice assistant', 'When you talk to the assistant, the text of what you said (speech is recognized by Apple’s speech service: when you are online, audio may be sent to Apple’s servers; offline, the iPhone recognizes it itself), the last few turns of the conversation, what the assistant remembers about you (for example your name, how to address you, the project type and your tastes — no sensitive data) , a description of the open screen and a short summary of your projects (names, city, area, budget and spending, tasks, stages, plans and rooms — without the project address or contacts) are sent to our server, which passes them to an AI model provider only to produce the answer. The server does not keep these texts. The assistant\'s memory stays on the iPhone: ask the assistant to forget something and it will.'],
      ['Assistant voice', 'To speak with a natural voice, the text of the assistant\'s answer (not your voice and not your words) is synthesized via OpenRouter (ElevenLabs, Microsoft) or Yandex SpeechKit. The server caches the ready audio of the assistant\'s answers (sentence by sentence), not linked to your installation, so the same phrase is not synthesized again; a phrase is deleted once it has not been played for 30 days, or earlier when the cache is full. An answer may include what the assistant knows about you, such as your name. Nothing else from the assistant or speech synthesis stays on the server.'],
      ['Finishing details from a scan', 'If you turn on AI analysis of small details (boxed-in pipes, beams, skirting, pipes, sockets and so on), up to 16 frames of each room from the scan are sent to the server and to an AI model provider for analysis. The frames are not stored: after the answer they are gone from the server.'],
      ['AI providers', 'Requests are processed by models via OpenRouter (Anthropic Claude, Google Gemini, OpenAI GPT, DeepSeek, ByteDance Seedream, Black Forest Labs FLUX), and by GigaChat (Sber) and Yandex (YandexGPT, YandexART). Answers in the helper chat and in Build Assistant, the English translation of your wishes for design, renders and plan edits and the analysis of document text for estimates may be prepared by our AI agent running on DeepSeek (China), which can search the web; web price search runs via OpenRouter: Anthropic\'s built-in web search (market prices for regular estimates; Exa if it is unavailable) and Exa (USA, estimates from documents), and if OpenRouter is unavailable, our AI agent may look up market prices; speech synthesis by ElevenLabs and Microsoft via OpenRouter and by Yandex SpeechKit. We do not pass them your installation ID. In the text of documents for estimates we replace phone numbers, e-mails, passport data, SNILS, account and card numbers with placeholders before sending; on page images, on photos and in the text you type yourself they remain visible to the model. GigaChat receives photos as files in its storage.'],
      ['Consent to AI processing', 'Before photos, documents, floor plans, request text or a voice command are first sent to third-party AI services, the app asks for your consent and says what is sent and to whom. Without consent, AI chat, design and rendering, recognition of photos, plans and documents, estimates from documents and the 3D house measurement do not work, and the voice assistant understands only simple commands; calculators, regular estimates and projects work as usual. AI looks up market prices for a regular estimate even without consent: it receives only the names and quantities of works and materials and the city. To withdraw consent: Profile → Voice Assistant → Privacy. Your answer is stored on the iPhone. The server keeps only a daily count of answers; it does not store the installation number — only its hash, so that one answer is not counted twice.'],
      ['Installation ID', 'The app creates a random installation ID. The server uses it for daily limits, the credit balance and purchases, to keep your document estimates, house scans, tenders and shared projects, and to answer support requests. The ID itself contains no personal data, but the contact you leave in a support request and what you enter in these sections are stored with it.'],
      ['Location', 'Only with your permission: to find your city for regional market prices and contractors, to find your land plot and to estimate solar panel output. For prices and contractor matching the server receives the city name and coordinates rounded to about 1 km (the city\'s own coordinates if you chose it by hand). If there are no prices for the city yet, the server keeps the city and these coordinates to add it to price collection; in demand statistics for house and canopy estimates the place is kept only to about 10 km. For a 3D house scan, the capture point is stored with the scan (to find the plot on the map) and deleted with it. To estimate solar output, the app sends the house location to our server, which rounds it to about 1 km and passes it to PVGIS, a service of the EU Joint Research Centre, without your installation ID; the server keeps the rounded point in its results cache.'],
      ['Camera and microphone', 'The camera is used for scans, measurements and photos; the microphone and speech recognition for voice commands. Recordings are not stored on the server.'],
      ['Technical events', 'Anonymous events (screens opened, errors) help us fix problems and contain no personal data. App authenticity is verified by Apple (App Attest); the key stays on the iPhone.'],
      ['Payments', 'Purchases go through Apple (App Store) or YooKassa on our website. We never receive your full card number. The server keeps the installation ID, credits, purchase receipts and an operations log (with the titles of your estimates from documents). The e-mail for the receipt goes to YooKassa; we keep it only if you turned on auto-renewal, together with the card type and its last 4 digits.'],
      ['Support', 'Messages and photos you send to support are stored on our server and seen by our support manager to help you. The manager gets only a Telegram notice with the request number and the screen name. Requests are kept as long as needed to answer them.'],
      ['Deleting your data', 'Contact support (in the app: Profile → Support, or on the support page) and we will delete your balance, requests and everything the server keeps for your installation.'],
      ['Children', 'The app is not directed to children under 13, and we do not knowingly collect their data.'],
      ['Changes', 'If this policy changes, the new version will appear on this page with a new date.'],
    ],
    contact: 'Questions about your data — on the support page:',
  },
};

export function privacy(lang) {
  const p = PRIVACY[lang] || PRIVACY.ru;
  const body = `<h1>${esc(p.title)}</h1><p class="muted">${esc(p.updated)}</p>`
    + p.sections.map(([h, t]) => `<h2>${esc(h)}</h2><p>${esc(t)}</p>`).join('')
    + `<h2>${lang === 'en' ? 'Contact' : 'Связь'}</h2><p>${esc(p.contact)} <a href="/support?lang=${lang}">/support</a></p>`;
  return layout(lang, p.title, body);
}

// MARK: Поддержка

const SUPPORT = {
  ru: {
    title: 'Поддержка СтройПлан 3D',
    intro: 'Быстрее всего — из приложения: Профиль → Поддержка. Там видно ваш баланс и ответы приходят прямо в приложение.',
    faq: [
      ['Не работает функция ИИ', 'Проверьте интернет и попробуйте ещё раз. Если не получилось, кредиты возвращаются сами. Напишите нам, что именно не вышло.'],
      ['Скан комнаты или дома', 'Скан комнаты и макет дома снаружи работают на iPhone с LiDAR (iPhone 12 Pro и новее, модели Pro). На других iPhone доступны контур комнаты по камере и замеры по фото.'],
      ['Лишнее в 3D‑модели', 'Откройте модель → «Править»: сотрите лишнее кистью, замажьте дыры, срежьте низ. Исходную модель можно вернуть.'],
      ['Оплата и возврат', 'Покупки в App Store возвращает Apple: reportaproblem.apple.com. Если кредиты не пришли после оплаты — напишите нам.'],
    ],
    formTitle: 'Написать в поддержку',
    contact: 'Как с вами связаться (e‑mail, телефон или Telegram)',
    message: 'Что случилось',
    send: 'Отправить',
    privacy: 'Политика конфиденциальности',
    thanks: 'Спасибо! Сообщение отправлено — ответим по указанному контакту.',
    back: 'Вернуться',
  },
  en: {
    title: 'BuildPlan 3D Support',
    intro: 'The fastest way is in the app: Profile → Support. Your balance is attached and replies arrive right in the app.',
    faq: [
      ['An AI feature does not work', 'Check your internet connection and try again. If it fails, credits are refunded automatically. Tell us what went wrong.'],
      ['Room or house scan', 'Room scans and the 3D house measurement need an iPhone with LiDAR (iPhone 12 Pro and later Pro models). Other iPhones can trace a room outline with the camera and measure from photos.'],
      ['Unwanted parts in a 3D model', 'Open the model → Edit: erase extras with a brush, patch holes, trim the bottom. You can always restore the original.'],
      ['Payments and refunds', 'App Store purchases are refunded by Apple: reportaproblem.apple.com. If credits did not arrive after paying, contact us.'],
    ],
    formTitle: 'Contact support',
    contact: 'How to reach you (email, phone or Telegram)',
    message: 'What happened',
    send: 'Send',
    privacy: 'Privacy Policy',
    thanks: 'Thank you! Your message has been sent — we will reply to the contact you gave.',
    back: 'Back',
  },
};

export function support(lang, error = '', draft = {}) {
  const s = SUPPORT[lang] || SUPPORT.ru;
  const body = `<h1>${esc(s.title)}</h1><p>${esc(s.intro)}</p>`
    + s.faq.map(([h, t]) => `<div class="card"><b>${esc(h)}</b><br>${esc(t)}</div>`).join('')
    + `<h2>${esc(s.formTitle)}</h2>${error ? `<p class="err">${esc(error)}</p>` : ''}
<form method="post" action="/support?lang=${lang}">
<label>${esc(s.contact)}<input name="contact" maxlength="120" value="${esc(draft.contact)}"></label><br><br>
<label>${esc(s.message)}<textarea name="text" rows="6" maxlength="2000" required>${esc(draft.text)}</textarea></label>
<input type="text" name="website" style="display:none" tabindex="-1" autocomplete="off">
<button type="submit">${esc(s.send)}</button></form>
<p class="muted"><a href="/privacy?lang=${lang}">${esc(s.privacy)}</a></p>`;
  return layout(lang, s.title, body);
}

export function supportThanks(lang) {
  const s = SUPPORT[lang] || SUPPORT.ru;
  return layout(lang, s.title, `<h1>${esc(s.title)}</h1><p>${esc(s.thanks)}</p><p><a href="/support?lang=${lang}">${esc(s.back)}</a></p>`);
}
