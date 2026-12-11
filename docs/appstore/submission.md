# Подача в App Store (первая версия, новый аккаунт)

План: один выход, сразу из нового аккаунта (путь Б в `new-developer-account.md`).
Кандидат — сборка 161 и следующие. Этот файл — что заполнить в App Store Connect и что проверить перед кнопкой «Отправить».

## 1. Порядок

1. Новый аккаунт, ключ API, Secrets/Variables в GitHub, новое приложение в App Store Connect — `new-developer-account.md`, разделы 2–3.
2. Сервер — `new-developer-account.md`, раздел 4: `APP_ATTEST_APP_ID` и `APPLE_BUNDLE_ID` со старым и новым значением через запятую.
3. Сервер обновлён до main со сборкой 161: `docs/deploy/2026-12.md`, раздел 0. Без этого тестовые покупки проверяющего Apple не начислят кредиты, а это отказ.
4. Покупки: `.github/asc-setup.request` → строки `setup`, `notify`.
5. Сборка: workflow «TestFlight — сборка и загрузка» → проверить сборку в TestFlight (раздел 5).
6. Тексты и скриншоты: workflow «ASO — тексты App Store» (с галочкой «Загрузить», скриншоты — из ветки `appstore-shots`).
7. В App Store Connect вручную: App Privacy (раздел 2), возрастной рейтинг (раздел 3), App Review Information (раздел 4), цена — бесплатно.
8. Отправка: версия + выбранные покупки вместе (раздел 6).

## 2. App Privacy (App Store Connect → App Privacy)

Ответы должны совпадать с `Markaryan/PrivacyInfo.xcprivacy`. Слежка (tracking): **нет**.

Связано с пользователем (номер установки), цель — функциональность приложения:

| Категория App Store | Что именно |
|---|---|
| Contact Info → Email Address, Phone Number | поле «как с вами связаться» в обращении в поддержку |
| Contact Info → Physical Address | адрес объекта |
| Contact Info → Other User Contact Info | контакты исполнителей задач |
| Contacts | исполнители задач, выбранные из Контактов |
| Location → Precise, Coarse | цены своего города, дом на карте и относительно солнца |
| User Content → Photos or Videos | фото для дизайна, сканов, приёмки |
| User Content → Customer Support | обращения в поддержку |
| User Content → Other User Content | проекты, сметы, тендеры, сканы, запросы к ИИ |
| Identifiers → User ID, Device ID | номер установки; ключ App Attest |
| Purchases → Purchase History | покупки кредитов и пакетов |
| Financial Info → Other Financial Info | бюджет и платежи объекта |
| Usage Data → Product Interaction | учёт кредитов; цели — функциональность и аналитика |

Не связано с пользователем:

| Категория | Цель |
|---|---|
| Diagnostics → Other Diagnostic Data | функциональность (отчёты об ошибках) |
| Usage Data → Advertising Data | реклама третьих сторон (счётчики показов и переходов к партнёрам) |

## 3. Возрастной рейтинг — что есть в приложении

Отвечайте по анкете Apple, исходя из этого:
- помощник с ИИ отвечает текстом и рисует картинки по запросу пользователя (темы — ремонт и интерьер);
- партнёрские предложения (реклама третьих сторон) — есть;
- публичного общения и ленты пользователей нет; ссылки на тендер и смету пользователь отправляет сам;
- браузера с открытым интернетом нет;
- насилия, азартных игр, медицины и т. п. нет.

## 4. App Review Information

- Вход не нужен (Sign-in required — нет).
- Контакт для проверяющего (имя, телефон, почта) — владелец вводит в App Store Connect, в репозиторий не кладётся.
- Notes — текст ниже. Перед отправкой пройти его шаги на сборке из TestFlight.

```text
Thank you for reviewing the app.

- No sign-in is required; all features are available right after launch.
- Room and house scanning use LiDAR (iPhone Pro / iPad Pro). Estimates, calculators, design from a photo and the AI assistant work on any iPhone.
- AI features (design from a photo, walk video, 360° photos, assistant) are processed by our server and third-party AI providers. Before the first AI request the app asks for consent; tap "Allow" to continue.
- AI features use credits. New installs receive a few free welcome credits; more can be bought with in-app purchases. Sandbox purchases are credited, so in-app purchases can be fully tested.
- Location (When In Use) is used to apply local prices to estimates and to place a house scan on the map.
- Support: Profile → Support.
```

## 5. Проверка сборки перед отправкой (TestFlight)

- Первый запуск: окно согласия перед первым запросом к ИИ; «Не сейчас» — приложение работает без ИИ.
- Покупка кредитов в TestFlight начисляет кредиты (сервер со сборкой 161).
- Каждая покупка, отправляемая на проверку, видна в приложении (раздел 6).
- Тексты на английском, испанском и китайском — без русских строк на основных экранах.

## 6. Какие покупки отправлять с версией

Проверяющий должен найти в приложении каждую отправленную покупку. Отправляйте только те, что не скрыты на сервере
(`BILLING_HIDDEN`, по умолчанию скрыты `pro_month, pro_year, business_month, credits_1500, pack_renovation`).
Хотите продавать скрытую покупку с первой версии — сначала уберите её из `BILLING_HIDDEN`, потом отправляйте.

`tools/asc_setup.py` (режимы `submit`, `submitv`, `fixsubmit`, `resubmit`, `replace`, `unresolved`, `iaps`) скрытые
покупки на проверку не отправляет и убирает их из черновика отправки, если его собрал прежний запуск; заметки для
проверяющего (у версии и у всех уже созданных покупок) называют только показанные. Список берётся из переменной
репозитория `BILLING_HIDDEN` в формате сервера (`credits_1500,pack_renovation`); переменной нет — значение по умолчанию
из `server/src/billing.js`; `none` — ничего не скрыто. Держите её такой же, как `BILLING_HIDDEN` в `.env` сервера; пустое
`BILLING_HIDDEN=` на сервере тоже значит «ничего не скрыто» — в переменной репозитория для этого пишите `none`.

Остальное — `docs/deploy/2026-12.md`, раздел 3: `BILLING_HIDDEN`, `MIN_PAID_BUILD`, `SANDBOX_*`.
