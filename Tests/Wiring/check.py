#!/usr/bin/env python3
"""Связки между разделами, которые не видит ни компилятор, ни тесты логики: код соберётся и без них, но заработает неверно.

Каждая проверка — где искать, что там должно быть и что сломается, если этого нет. Проверка с `when` ждёт своей функции:
её ещё нет в приложении — пропускаем. Запуск: python3 Tests/Wiring/check.py (из корня); выход 1 — связка потерялась.
"""
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SOURCES = {}
for folder, _, names in os.walk(os.path.join(ROOT, "Markaryan")):
    for name in names:
        if name.endswith(".swift"):
            path = os.path.join(folder, name)
            with open(path, encoding="utf-8") as f:
                text = f.read()
            # Комментарии не считаются: в них имена остаются и после того, как вызов пропал.
            SOURCES[os.path.relpath(path, ROOT)] = re.sub(r"(?m)^\s*//.*$|(?<!:)//.*$", "", text)

failed = []
passed = skipped = 0


def anywhere(pattern):
    return [path for path, text in SOURCES.items() if re.search(pattern, text)]


def body(file, head):
    """Тело функции, свойства или типа, заголовок которого подходит под head: от первой «{» до парной «}»."""
    text = next((t for p, t in SOURCES.items() if p.endswith(file)), None)
    found = re.search(head, text) if text else None
    if not found:
        return None
    depth, start = 0, None
    for i in range(found.end(), len(text)):
        if text[i] == "{":
            depth += 1
            start = i if start is None else start
        elif text[i] == "}":
            depth -= 1
            if depth == 0:
                return text[start:i + 1]
    return None


def check(name, ok, why, when=True):
    global passed, skipped
    if not when:
        skipped += 1
    elif ok:
        passed += 1
    else:
        failed.append(f"{name}: {why}")


def before(text, first, second):
    """Оба есть, и первое стоит раньше второго."""
    a, b = text.find(first), text.find(second)
    return 0 <= a < b


# --- Команды Siri -------------------------------------------------------------------------------------------------------

# Apple отбрасывает уже загруженную сборку (ошибка 90626), если в названии или описании команды есть слова «iPhone», «Siri» и
# другие её имена: сборка просто не появляется в TestFlight.
with open(os.path.join(ROOT, "Markaryan/Localizable.xcstrings"), encoding="utf-8") as f:
    STRINGS = json.load(f)["strings"]


def spoken(value):
    """Все переводы строки, вместе с вариантами для iPhone и iPad."""
    if isinstance(value, dict):
        for key, inner in value.items():
            if key == "stringUnit":
                yield inner.get("value", "")
            else:
                yield from spoken(inner)


intent_words = set()
for path in anywhere(r": (?:AppIntent|LiveActivityIntent|AppEntity|AppShortcutsProvider)\b"):
    intent_words.update(re.findall(r'(?:IntentDescription\(|LocalizedStringResource = |@Parameter\(title: |requestValueDialog: |shortTitle: )"((?:[^"\\]|\\.)*)"',
                                   SOURCES[path]))
named = [word for word in sorted(intent_words)
         if any(re.search(r"iphone|ipad|ipod|apple|siri|айфон|айпад", text, re.I) for text in [word, *spoken(STRINGS.get(word, {}))])]
check("Слова команд Siri", len(intent_words) > 20 and not named, f"Apple не примет сборку, уберите её имена из команды: {named}")

# --- Оплаченное не платят дважды и не теряют --------------------------------------------------------------------------

enlist = body("GeometryLockedRender.swift", r"func enlist\(")
check("Кадр прогулки в фоне", enlist and "paidKey(request" in enlist,
      "enlist берёт ключ не из paidKey — за один кадр могут списать дважды", when=enlist is not None)

waiting = body("BackgroundAI.swift", r"func urlSession\([^{]*didCompleteWithError") or ""
check("Макет дома, досчитанный без приложения", before(waiting, "HouseScanCenter.shared.landed(", "DocEstimateCenter.shared.landed("),
      "в BackgroundAI ответ /wait сначала должен достаться HouseScanCenter, иначе готовый макет дома не ляжет на место",
      when=bool(anywhere(r"class HouseScanCenter")) and bool(re.search(r"func landed\(", SOURCES.get("Markaryan/Core/HouseScanCenter.swift", ""))))

check("Готовый файл сметы", "DocEstimateCenter.shared.landed(" in waiting, "смета, досчитанная без приложения, не ложится на место")

check("Ответ, который пришёл без приложения", before(body("PaidDelivery.swift", r"static func deliver\(") or "", "AppStore.main().flush()", "vault.close(ticket.id)"),
      "билет стирается раньше, чем результат записан на диск: закроют приложение — оплаченного нет нигде")

# --- Деньги ----------------------------------------------------------------------------------------------------------

works = "AppStore+Works.swift"
winner = body(works, r"func putWinner\(") or ""
check("Цена выбранного мастера", "bidTransfer(" in winner and "answer: answer" in winner and "budgetItems.append" not in winner and "budgetItems[" not in winner,
      "putWinner пишет статью мимо книги трат — цена мастера молча прибавится к смете")
check("Оплаченный платёж в «Ждут вас»", "waitingPayments" in (body(works, r"func waiting\(in \w+: ProjectWorkspace") or ""),
      "waiting(in:) узнаёт оплату по одной статье «payment-…» — оплаченный из другой статьи висел бы просроченным")

# --- «Отменить» возвращает всё ----------------------------------------------------------------------------------------

delete_plan = body("AppStore.swift", r"func deletePlan\(_ \w+: FloorPlan\)") or ""
purge_plan = body("DataDeletion+App.swift", r"func purge\(plan ?\w*: FloorPlan") or ""
renders = bool(anywhere(r"class RoomRenderJobs"))
check("Удаление комнаты: рендеры", "RoomRenderJobs" not in delete_plan and "RoomRenderJobs.shared.stop" in purge_plan,
      "остановка рендеров стоит в deletePlan, а не в purge(plan:) — «Отменить» вернёт комнату без них", when=renders)
check("Удаление комнаты: прогулки и сканы после ремонта", "otherWalkTargets(" in purge_plan and "scanTargets(" in purge_plan and "purge(plan: scan" not in delete_plan,
      "прогулки других вариантов или сканы стираются мимо purge(plan:) — «Отменить» их не вернёт", when=renders)
check("Удаление комнаты: оплаченный дизайн", before(purge_plan, "keepDesigns(", "UndoTrash.put("),
      "варианты дизайна нужно положить в «Оплаченные» раньше, чем уедут их картинки", when=bool(anywhere(r"func keepDesigns\(")))

purge_design = body("RoomDesigns+App.swift", r"func purge\(design: DesignProposal") or ""
check("Удаление варианта дизайна", before(purge_design, "keepDesigns(", "UndoTrash.put(") and "UndoCenter.shared.deleted(" in purge_design,
      "вариант удаляется без «Отменить» или его картинки уедут раньше, чем оплаченное ляжет в «Оплаченные»")

purge_object = body("DataDeletion+App.swift", r"func purge\(_ \w+: ProjectWorkspace") or ""
check("Оплаченные файлы для программ", "CADJobCollector.refresh()" in SOURCES["Markaryan/MarkaryanApp.swift"]
      and "CADJobCollector.forget(object:" in purge_object and "CADJobCollector.forget(room:" in purge_plan,
      "готовые IFC и STEP не забираются сами или пропадут вместе с объектом и комнатой", when=bool(anywhere(r"enum CADJobCollector")))

check("«Отменить» после смены объекта", "store.inside(object" in (body("UndoCenter.swift", r"func show\(_ toast: AppToast") or ""),
      "вернётся не туда, где удалили, а в объект, который открыт сейчас")

# --- Уведомления и сообщения ------------------------------------------------------------------------------------------

receivers = [p for p, t in SOURCES.items() for _ in re.findall(r"didReceive response: UNNotificationResponse", t)]
check("Касание уведомления", len(receivers) == 1, f"обработчиков касания {len(receivers)} ({', '.join(receivers)}), нужен один")
touch = body("BackgroundAI.swift", r"didReceive response: UNNotificationResponse[^{]*") or ""
check("«Позвонить» в уведомлении", before(touch, "TaskReminders.callURL(", "DeepLinkCenter"),
      "кнопка «Позвонить» должна сработать раньше, чем откроется экран", when=bool(anywhere(r"func callURL\(")))

# NoticesShots.swift — показ для снимков экрана (только DEBUG): живых сообщений он не показывает.
banners = [p for p, t in SOURCES.items() if not p.endswith("NoticesShots.swift") for _ in re.findall(r"HelperNoticeBanner\(\)", t)]
check("Окно сообщений", banners == ["Markaryan/Core/NoticeWindow.swift"] and "NoticeWindow.shared.install()" in SOURCES["Markaryan/MarkaryanApp.swift"],
      f"сообщения должны жить только в своём окне, а стоят в: {', '.join(banners) or 'нигде'}")

# --- Ника и поиск -----------------------------------------------------------------------------------------------------

nika = SOURCES["Markaryan/Views/VoiceAssistant.swift"]
check("Ника: «Предмет в 3D»", "case .photo: return .item3D" in nika, "просьба снять предмет или двор открывает другой экран")
check("Выключенная съёмка дома", "house.isOff" in (body("VoiceAssistant.swift", r"private func open\(_ place: AppPlace") or "")
      and "item.isOff" in (body("AppSearchView.swift", r"func functionRow\(") or ""),
      "Ника и поиск ведут к съёмке, которую сервер сейчас не примет")

# --- «Договор с мастером» ---------------------------------------------------------------------------------------------

deals = bool(anywhere(r"struct WorkContractsView"))
check("Экран «Договор с мастером»", "ContractsPlace(id: nil)" in SOURCES["Markaryan/Views/PlaceScreen.swift"] and "ContractsPlace(id: id)" in SOURCES["Markaryan/Views/PlaceScreen.swift"],
      "места .contracts и .contract открывают «Документы», а не договор", when=deals)
store_text = SOURCES["Markaryan/Core/AppStore.swift"]
check("Паспорта из договоров", "ContractFiles(object: workspace.id).removeAll()" in purge_object and "ContractFiles(object: copyID).removeAll()" in store_text,
      "паспорта удалённого объекта или отменённой копии останутся на телефоне", when=deals)
check("Паспорта при переносе и копии", ".hand(contract.id" in SOURCES.get("Markaryan/Core/LooseMove+App.swift", "") and "ContractFiles(object: id).carry(" in store_text,
      "у договора в новом объекте пропадут паспорта и подписанная бумага", when=deals)

# --- «Сравнить магазины» ---------------------------------------------------------------------------------------------

shops = bool(anywhere(r"struct ShopCompareView"))
check("Экран «Сравнить магазины»", bool(re.search(r"case \.compareShops:[^c]*ShopCompareView\(", SOURCES["Markaryan/Views/PlaceScreen.swift"])),
      "место .compareShops открывает закупку, а не сравнение", when=shops)
check("Цены магазинов, найденные без приложения", '"shop_prices": shopPrices' in SOURCES["Markaryan/Core/PaidDelivery.swift"],
      "оплаченный ответ не ляжет в закупку", when=shops)
check("Цены магазинов при переносе", "ShopPriceBook.merged(" in (body("LooseMove.swift", r"static func joined\(_ list: ShoppingList") or "")
      and "ShopPriceBook.merged(" in (body("RoomMove.swift", r"func handOver\(source key:") or ""),
      "при переносе комнаты или «Без объекта» оплаченные цены магазинов пропадут", when=shops)

# --- «Уровень» --------------------------------------------------------------------------------------------------------

check("Экран «Уровень»", "case .bubbleLevel: return AnyView(LevelPage())" in SOURCES["Markaryan/Views/PlaceScreen.swift"]
      and "case .bubbleLevel: return .ruler" not in SOURCES["Markaryan/Views/AppNavigator.swift"],
      "место .bubbleLevel открывает рулетку, а не уровень", when=bool(anywhere(r"struct LevelPage")))

# --- «Ссылка мастеру» -------------------------------------------------------------------------------------------------

crew = bool(anywhere(r"class CrewInbox"))
check("Ответы мастеров", "CrewInbox.shared.start(self)" in SOURCES["Markaryan/Core/AppStore.swift"],
      "AppStore.init не запускает CrewInbox — ответы мастера придут, только когда откроют экран ссылки", when=crew)
check("Экран «Ссылка мастеру»", bool(re.search(r"case \.crewLink\(let \w+\): return AnyView\(CrewLinkPlace\(", SOURCES["Markaryan/Views/PlaceScreen.swift"])),
      "место .crewLink открывает не экран ссылки", when=crew)
check("Отчёт мастера по ссылке", not anywhere(r'"%@–%@ · людей: %lld"\.tr, report\.from'),
      "у отчёта по ссылке нет часов и числа людей — писать report.hours, а не «– · людей: 0»", when=crew)
check("«Кто видит объект»: ссылка мастеру", "crew.links" in open(os.path.join(ROOT, "server/src/links.js"), encoding="utf-8").read(),
      "сервер не показывает страницу мастера в списке ссылок — её нельзя закрыть", when=crew)

# --- Общий доступ -----------------------------------------------------------------------------------------------------

request = body("ServerAIClient.swift", r"static func request\(_ \w+: URL") or ""
check("Чья это ссылка", "X-Object-ID" in request, "ссылка не помнит свой объект — её нельзя закрыть в «Кто видит объект»")
check("Правки, сделанные без связи", 'network.whenBack("objects")' in store_text and "ObjectSync.sendWaiting(self)" in (body("AppStore.swift", r"func exchangeSharedObject\(") or ""),
      "общий объект не уйдёт, когда вернётся связь или снова откроют приложение")
check("Удалили объект — доступ закрыт", bool(anywhere(r"ObjectSync\.closeDeleted\(")), "код и ссылки удалённого объекта остаются открытыми")
check("Удалили аккаунт — доступ закрыт", bool(anywhere(r"ObjectSync\.farewell\(")), "общие объекты и ссылки остаются открытыми")

# --- Уведомления ------------------------------------------------------------------------------------------------------

news = bool(anywhere(r"class NewsCenter"))
info = open(os.path.join(ROOT, "Markaryan/Info.plist"), encoding="utf-8").read()
check("Напоминания и новости", "NewsCenter.shared.start(self)" in SOURCES["Markaryan/Core/AppStore.swift"],
      "AppStore.init не запускает NewsCenter — напоминания не переставляются после правок", when=news)
check("Фоновое обновление", "BackgroundRefresh.register()" in SOURCES["Markaryan/Core/BackgroundAI.swift"]
      and "BGTaskSchedulerPermittedIdentifiers" in info and "<string>fetch</string>" in info,
      "iPhone не разбудит приложение: нет регистрации или разрешения в Info.plist (без номера задачи приложение ещё и упадёт)", when=news)
check("Номер фонового обновления", (re.search(r'static let identifier = "([^"]+)"', next((t for p, t in SOURCES.items() if p.endswith("BackgroundRefresh.swift")), "")) or [0, "?"])[1] in info,
      "номер задачи в коде и в Info.plist разный", when=news)
check("Напоминания ставит одно место", not [p for p in anywhere(r"UNCalendarNotificationTrigger\(") if not p.endswith("ReminderCenter.swift")],
      "экран ставит напоминание сам: пересборка о нём не знает, и придёт два", when=news)
check("«Без подробностей» и честное примечание", bool(anywhere(r"(?<!struct )\bNotifyExtras\(\)")),
      "экран «Уведомления» без карточки NotifyExtras()", when=news)
check("Разрешение на уведомления", not [p for p in anywhere(r"UNUserNotificationCenter\.current\(\)\.requestAuthorization") if not p.endswith("NotifyPrefs.swift")],
      "экран спрашивает iPhone сам — звать NotifyPermission.ask(): она помнит «тихое» разрешение и пересобирает напоминания", when=news)

# --- «Участок» --------------------------------------------------------------------------------------------------------

plot = bool(anywhere(r"enum ParcelHouse"))
check("Экран «Участок»", "case .parcel: return AnyView(ParcelView(" in SOURCES["Markaryan/Views/PlaceScreen.swift"],
      "место .parcel открывает не участок", when=plot)
check("Снятый дом на участке", bool(anywhere(r"ParcelHouse\.measured = ")),
      "при запуске не поставлен ParcelHouse.measured — снятый с улицы дом на участок не предложат (fix/new-parcel.md)",
      when=plot and bool(anywhere(r"class HouseScanCenter")))
check("Прочитанная выписка", '"land_plot": return .parcel' in SOURCES["Markaryan/Core/ResultOpener.swift"],
      "оплаченный ответ о выписке не открывает «Участок»", when=plot)

# --- Схемы ответа ИИ --------------------------------------------------------------------------------------------------


def broken(text):
    """Схема, которую телефон не разберёт: в ИИ молча уйдёт пустая, и ответ придёт в любой форме."""
    try:
        json.loads(text)
        return ""
    except ValueError as error:
        return str(error)


schemas = [(path, text) for path, source in SOURCES.items()
           for text in re.findall(r'#"""\n(.*?)"""#', source, re.S) + re.findall(r'#"(\{.*?\})"#', source) if re.search(r'"type"\s*:', text)]
bad = [f"{path}: {broken(text)}" for path, text in schemas if broken(text)]
check("Схемы ответа ИИ", schemas and not bad, "не разбирается — " + "; ".join(bad))

print("\n".join("✗ " + f for f in failed) if failed else f"Связки на месте: {passed}, ждут своей функции: {skipped}")
sys.exit(1 if failed else 0)
