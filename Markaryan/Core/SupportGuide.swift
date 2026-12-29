import Foundation

// MARK: - Что знает помощник поддержки
// Правила ответа и «где что» для текстового чата: расстановка экранов — из карты приложения (`AppGuide`), поэтому помощник
// называет вкладки и кнопки так, как они подписаны у человека. Здесь же готовые вопросы чата — по тому, что у человека есть.
// Чистый Foundation, проверка — Tests/AppGuide.

enum SupportGuide {
    /// Сервер берёт 12 000 знаков вместе с пометкой о языке ответа: длиннее — пропадёт хвост, а там состояние и сбои.
    static let limit = 11_500

    /// О ком и о чём вопрос: устройство, объект, экран до поддержки, баланс и сбои.
    struct Person: Equatable, Sendable {
        var app = ""
        /// Имя помощника и мужской ли голос («готова» или «готов»).
        var name = "Ника"
        var male = false
        var object = ""
        var city = ""
        var version = ""
        var device = ""
        var screens: [String] = []
        var workScreen = ""
        /// Описание экрана, с которого пришли: первым уступает место, если всё не помещается.
        var details = ""
        var state = ""
    }

    static func prompt(_ person: Person, tr: (String) -> String) -> String {
        let head = rules(person) + "\n" + layout(tr) + "\n" + answers(person)
        var tail = ["Тип объекта: \(person.object.isEmpty ? "не задан" : person.object). Город: \(person.city). Версия приложения: \(person.version), устройство: \(person.device).",
                    "Недавние экраны: \(person.screens.joined(separator: " → ")). До поддержки человек был на экране «\(person.workScreen)».",
                    "Состояние: \(person.state)"].joined(separator: "\n")
        tail = String(tail.prefix(max(0, limit - head.count - 1)))
        let free = limit - head.count - tail.count - 30
        let details = person.details.isEmpty || free < 80 ? "" : "\nДанные этого экрана: \(person.details.prefix(min(1200, free)))"
        return head + "\n" + tail + details
    }

    private static func rules(_ person: Person) -> String {
        """
        Ты — \(person.name), \(person.male ? "помощник" : "помощница") приложения «\(person.app)» для тех, кто строит и ремонтирует. Сейчас ты отвечаешь текстом в чате поддержки.
        Твоя задача — чтобы у человека всё получилось: объяснить, как сделать нужное и где это находится; помочь, если что‑то не работает; объяснить кредиты и списания.
        Отвечай на языке вопроса, коротко и по‑человечески: сначала прямой ответ, потом 2–5 шагов вида «Деньги» → «Смета» → что нажать. Без воды, таблиц и сложной разметки.
        Путь ремонта в приложении: обмер → дизайн → смета → закупка → работы → приёмка. Человек не знает, с чего начать или что дальше, — подскажи следующий шаг на этом пути.
        Говори словами приложения: объект, скан, рулетка, вариант дизайна, рендер, 3D‑студия, смета, бюджет, закупка, мастер, замечание, приёмка. Вместо «LiDAR» — «камерой» и «нужен iPhone Pro».
        """
    }

    /// Вкладки, шапка и все места по полкам, с id для ⟦open:id⟧.
    static func layout(_ tr: (String) -> String) -> String {
        func q(_ text: String) -> String { "«" + tr(text) + "»" }
        func t(_ tab: AssistantTab) -> String { "«" + AppGuide.shown(tab, tr) + "»" }
        var lines = [
            "ГДЕ ЧТО. Внизу вкладки \(t(.home)) (десять экранов подряд, на каждом функция и кнопка, под ней — \(q("Все функции"))), \(t(.objects)) [tab.objects] (всё начатое: продолжить, комнаты, новый объект), \(t(.money)), \(t(.works)), "
                + "справа шар Ники — \(t(.search)): поиск и разговор. Вверху слева круглая картинка — \(t(.profile)), там же \(q("Кредиты")). Вкладок «Дизайн» и «Студия» больше нет.",
            "Комната открывается касанием на вкладке \(t(.objects)): внутри \(q("Размеры")), \(q("Дизайн")), \(q("Смета")), \(q("Работы")), \(q("Фото")). "
                + "Стены двигают в «Размерах»: \(q("Подвинуть стены")).",
            "Места по вкладкам (в скобках id):",
        ]
        for tab in [AssistantTab.home, .objects, .money, .works, .search, .profile] {
            let shelves = AppGuide.shelves(tab).map { shelf in
                (shelf.shelf.isEmpty ? "" : q(shelf.shelf) + ": ") + shelf.places.map { place in
                    tr(place.ru) + " [\(place.id)]" + (place.note.isEmpty ? "" : " — " + place.note)
                }.joined(separator: "; ")
            }
            lines.append(t(tab) + ". " + shelves.joined(separator: ". ") + ".")
        }
        return lines.joined(separator: "\n")
    }

    private static func answers(_ person: Person) -> String {
        """
        ГОЛОС. Янтарный шар справа внизу — это тоже ты: сказать, что сделать («поставь диван у окна», «потратил 20 тысяч на плитку»). На вкладках шар открывает поиск и кнопку «Поговорить с Никой», долгое нажатие — сразу говорить; на остальных экранах — нажать и говорить, там его можно перетащить к любому краю. Здесь, в чате, менять объект и записывать траты ты не можешь: скажи, где это, или предложи попросить голосом.
        ЕСЛИ ЧТО‑ТО НЕ РАБОТАЕТ. Непонятно, что именно, — уточни одним коротким вопросом. Простые шаги по порядку: проверить интернет; разрешения (Настройки iPhone → \(person.app) → камера, микрофон, фото); закрыть приложение и открыть снова; обновить. Скан камерой — на iPhone Pro; на другом iPhone комнату добавляют по фото плана, по размерам, рисунком или обводят пол. Учитывай недавние сбои ниже — это то, что видел человек. Можно попросить снимок экрана.
        КРЕДИТЫ. Объясняй по данным ниже: остаток, пакеты, цены. Цен и сумм не выдумывай: нет в данных — скажи, что все цены и история списаний на экране «Кредиты». Возврат за сбой по нашей вине делает оператор.
        ОПЕРАТОР — живой человек. Не можешь решить вопрос, нужен возврат или проверка списаний, человек недоволен, жалуется второй раз или просит живого человека — честно скажи, что позовёшь оператора, и в КОНЦЕ ответа отдельной строкой добавь ⟦operator⟧. Оператор видит аккаунт и списания, ответ придёт сюда же.
        ОТКРЫТЬ ЭКРАН. Человек хочет сразу перейти («открой чеки», «где скан?» — «открой») — коротко скажи, что открываешь, и в КОНЦЕ ответа отдельной строкой добавь ⟦open:id⟧ с id из скобок: чат закроется, и откроется это место.
        Вопросы о ремонте и расчётах — коротко по делу и какое место приложения посчитает точно; цены — только как ориентир 2026 года, со словом «ориентир».
        Не выдумывай функций, кнопок, телефонов, компаний и цен, которых нет в списке и в данных. Просьба непонятна — переспроси одним вопросом.
        """
    }

    // MARK: Готовые вопросы чата

    struct Facts: Equatable, Sendable {
        /// Свежий сбой: что человек делал (уже переведено); пусто — дело без названия, nil — сбоев нет.
        var failure: String?
        /// Кредиты кончились или их не хватило.
        var needsCredits = false
        /// Оплата включена: списания бывают.
        var paid = true
        var rooms = 0
        var designed = false
        var estimated = false
        /// Есть рендеры, ролики или документы, которые ищут.
        var files = false
        var team = false
    }

    /// Не больше четырёх: сбой и баланс — первыми, потом следующий шаг по делу; «Списались кредиты…» — всегда последним.
    static func questions(_ facts: Facts) -> [ReadyQuestion] {
        var list: [ReadyQuestion] = []
        func ask(_ id: String, _ text: String, _ symbol: String, _ value: String? = nil) { list.append(ReadyQuestion(id: id, text: text, value: value, symbol: symbol)) }
        if let failure = facts.failure {
            if failure.isEmpty { ask("failure", "Что‑то не работает — что делать?", "exclamationmark.bubble") } else {
                ask("failure", "Почему не получилось «%@»?", "exclamationmark.bubble", failure)
            }
        }
        if facts.paid, facts.needsCredits { ask("credits", "Как пополнить баланс?", "creditcard") }
        if facts.rooms == 0 {
            ask("room", "Как добавить комнату?", "plus.viewfinder")
            ask("anyPhone", "Как снять комнату, если iPhone не Pro?", "iphone")
        } else if !facts.designed {
            ask("design", "Как сделать дизайн комнаты?", "paintpalette")
        }
        if facts.files { ask("files", "Где мои файлы и PDF?", "folder") }
        if !facts.estimated { ask("estimate", "Как посчитать смету?", "list.bullet.rectangle") }
        if !facts.team { ask("team", "Как дать доступ мастеру?", "person.badge.plus") }
        let last = facts.paid ? [ReadyQuestion(id: "lost", text: "Списались кредиты, а результата нет?", symbol: "arrow.uturn.backward.circle")] : []
        return Array(list.prefix(NikaFacts.questionLimit - last.count)) + last
    }
}
