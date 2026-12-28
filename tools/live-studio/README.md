# Живая студия

Дом с участком, который крутят пальцем, нажимают и достраивают (вкладка «Снаружи» в студии, «Рентген» в «Электрике и трубах»).
Страница на three.js живёт внутри приложения: `Markaryan/LiveStudio/` (собранное) ← `tools/live-studio/` (исходники).

- **Собрать**: `npm i three@0.170.0 esbuild` в этой папке, затем `bash build.sh`. Обновит `live.js`, `index.html` и `strings.json`.
- **Слова** — по‑русски через `t('…')`; список собирает `strings.py`, переводы — `Localizable.xcstrings`. Нет перевода — тест `LiveHouse` красный.
- **Данные** — `house.json` от приложения (`Core/LiveHouse.swift`), вопросы к приложению — `ask(вид, данные)` в `src/main.js`, ответы — `Views/LiveHouseView.swift`.
- **Проверить в браузере**: `node test/serve.js 8126`, открыть `/villa/`, `/dacha/`, `/left/`, `/north/`; снимки — `node test/shot.js villa "js@@мс@@имя"`.
  Дома для проверки делает `test/prep.py`. Ошибка страницы в приложении не страшна: студия показывает обычный 3D‑дом.
