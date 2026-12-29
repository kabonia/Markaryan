# Сборка на своём Mac

Когда GitHub Actions недоступен, приложение можно собрать и отправить в TestFlight со своего Mac. Код по‑прежнему лежит на GitHub.

## Что нужно на Mac

- Xcode 26 или новее, один раз открытый. Вход: Xcode → Settings → Accounts → Apple ID команды разработчика `QFKA6588C4`.
- Свободно 25 ГБ и больше.
- Настоящий `Markaryan/AIServer.plist`: адрес сервера и токен приложения. В git его нет. Обычно он лежит в прежней папке
  проекта на этом Mac. Поле `OPENROUTER_API_KEY` должно быть пустым: ключи ИИ хранятся только на сервере.

## Команды

```bash
bash tools/mac-testflight.sh check     # проверить, что код собирается; ничего не загружает
bash tools/mac-testflight.sh archive   # собрать и подписать выпуск, не загружая
bash tools/mac-testflight.sh upload    # собрать и отправить в TestFlight
```

Журналы — в `build/mac/`. Номер сборки ставится сам и всегда больше прошлого.

## Снимки экранов без GitHub

`bash tools/mac-shots.sh` собирает приложение для симулятора и снимает экраны из `tools/mac-shots.routes` днём и вечером
(папка `build/mac/shots`). `PUSH=ui-shots-284 bash tools/mac-shots.sh` — ещё и кладёт снимки в отдельную ветку. `SMALL=1` — на маленьком iPhone. На время снимков настоящий `AIServer.plist` убирается и потом
возвращается: экраны не ходят на сервер и не тратят кредиты.
