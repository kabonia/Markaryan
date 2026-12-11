# Переезд на новый аккаунт разработчика Apple

Team ID и bundle ID в коде больше не зашиты: проект и workflow берут их из настроек.
Пока настройки не заданы, всё работает как раньше (команда QFKA6588C4, com.sochiart.markaryan).

## 1. Какой путь

**А. Приложение уже вышло в App Store** → перенос приложения (App Transfer) из старого аккаунта:
App Store Connect → приложение → App Information → Transfer App. Сохраняются bundle ID, отзывы,
покупатели и покупки. Меняется только Team ID.
Перед переносом выпустите обновление, в котором ID установки хранится и вне связки ключей
(задача «Анализа»). Без этого после переноса приложение не найдёт старый ID и баланс кредитов пропадёт:
связка ключей привязана к команде.

**Б. Приложение только в TestFlight** → новое приложение в новом аккаунте с новым bundle ID
(старый закреплён за старой командой), например `com.<ваш-домен>.smetapro`.
Имя «СметаПро» занято карточкой в старом аккаунте: переименуйте или удалите её.
Для тестировщиков это другое приложение: новая ссылка TestFlight; проекты переносятся через резервную копию.

## 2. Новый аккаунт (делает владелец)

1. Agreements, Tax, and Banking: соглашение Paid Apps, налоги, банк — без них покупки не работают.
2. App Store Small Business Program: комиссия Apple 15% вместо 30% (доход до $1 млн в год).
3. Ключ API: Users and Access → Integrations → App Store Connect API → Team Keys, роль Admin.
4. Только путь Б: Certificates, Identifiers & Profiles → Identifiers → «+» → App ID с новым bundle ID;
   затем App Store Connect → Apps → «+» → New App с этим bundle ID.

## 3. GitHub: Settings → Secrets and variables → Actions

- Secrets: `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` — от нового ключа.
- Variables: `TEAM_ID` — новый Team ID (10 знаков, developer.apple.com → Membership);
  `BUNDLE_ID` — только для пути Б.

Live Activity получает `BUNDLE_ID.LiveActivity` сам. Xcode в CI сам создаст сертификаты и профили.

## 4. Сервер (переменные окружения, перезапуск)

- `APP_ATTEST_APP_ID` = `<TEAM_ID>.<BUNDLE_ID>` — проверка App Attest.
- `APPLE_BUNDLE_ID` = `<BUNDLE_ID>` — проверка покупок (для пути А не меняется).

На время переезда задайте старое и новое значение через запятую, чтобы старые сборки продолжали работать.

## 5. Покупки и выпуск

- Только путь Б: в `.github/asc-setup.request` строка `setup` — покупки и подписки создаются заново
  с теми же идентификаторами, сервер менять не нужно; строка `notify` — уведомления App Store на сервер.
- Сборка — как обычно, workflow «TestFlight — сборка и загрузка».
- Тексты страницы — workflow «ASO — тексты App Store».
