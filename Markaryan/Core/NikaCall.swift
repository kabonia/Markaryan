import Foundation

// MARK: - Разговор с Никой: что написать в панели и в плашке
// В звонке нет текста речи, поэтому подпись должна быть честной и короткой: «Слушаю» — только когда микрофон включён, «Не
// слушаю» — когда выключен, и рядом — что сделать. Одна таблица на панель и на плашку: крупно — состояние или результат в
// три‑четыре слова, мелко — подсказка, кнопки — по делу. Здесь слова и правила, без экрана и звука; проверка — Tests/AppGuide.

enum NikaCall {
    enum Pause: Equatable, Sendable {
        /// Сама: после «спасибо, всё», трёх минут без просьб, камеры, клавиатуры.
        case rest
        /// Микрофон выключил человек.
        case muted
        case phoneCall, headphones
        /// Переписку свернули: микрофона в ней нет, касание вернёт её на место.
        case typing
    }

    enum State: Equatable, Sendable {
        case connecting
        case listening
        /// Голос слышен, слова распознаются.
        case hearing
        case thinking
        /// Ответа долго нет: связь слабая; `failed` — больше не ждём, предлагаем повторить.
        case slow(failed: Bool)
        case speaking
        /// Экран ещё едет: «Открываю приёмку».
        case opening(String)
        /// Сделано, итог — на языке приложения («Открыла приёмку», «Записала 20 000 ₽»); `detail` — «из 1 200 000 ₽»; `undo` — можно
        /// отменить, `show` — есть где посмотреть.
        case done(String, detail: String = "", undo: Bool, show: Bool = false)
        /// Несколько дел за одну просьбу: «Сделано дел: 3», под ним — список, у каждого своё «Отменить».
        case deeds(String, detail: String)
        /// Открыт занятый экран — скан, подпись, форма с введённым: не закрываем и не обещаем открыть потом.
        case busy
        case paused(Pause)
        /// Фраза показалась сказанной не Нике.
        case notForMe
        /// Слов не разобрать; `again` — уже второй раз подряд.
        case unclear(again: Bool)
        case offline
        case aiOff
        /// Кредиты кончились; `need` («4 кредита») и `have` — если не хватило на платное.
        case credits(need: String?, have: Int)
        /// «Рендер · 4 кредита» — вопрос с ценой: `button` — «Сделать · 4 кредита».
        case price(String, button: String)
        /// «Удалить кухню?»
        case erase(String)
        /// Любой другой вопрос: «Записать 20 000 ₽ на плитку?» — «Записать» (`AssistantRisk.yes`) и «Не надо».
        case confirm(String, detail: String = "", yes: String, no: String = "Не надо")
        /// «Что из этого: «Аванс» или «Первый этап»?» — кнопка на каждый ответ.
        case choice(String, [String])
        /// Не вышло: причина в трёх‑четырёх словах.
        case failed(String)
        case micDenied, micBusy
        /// Просили снимок к вопросу, а камера запрещена в «Настройках».
        case cameraDenied
        /// Голос не прозвучал или выключен: слова ответа — в чате, `why` — почему.
        case silent(String)
    }

    enum Button: Equatable, Sendable {
        /// Подпись даёт сам вопрос: «Сделать · 4 кредита», «Записать», «Удалить».
        case yes(String)
        /// Один из ответов на «Что из этого?» — номер и готовый текст.
        case pick(Int, String)
        /// «Не надо»; у вопроса о кредите за ответ — «Не сейчас».
        case no(String)
        /// `allowMic` — «Разрешить»: микрофон или камера, раздел приложения в «Настройках» один.
        case undo, undoAll, show, topUp, turnOnAI, again, write, allowMic, read

        /// Слово на кнопке — на языке приложения.
        func title(_ tr: (String) -> String) -> String {
            switch self {
            case .yes(let text), .no(let text): return tr(text)
            case .pick(_, let text): return text
            case .undo: return tr("Отменить")
            case .undoAll: return tr("Отменить всё")
            case .show: return tr("Показать")
            case .topUp: return tr("Пополнить")
            case .turnOnAI: return tr("Включить")
            case .again: return tr("Повторить")
            case .write: return tr("Написать")
            case .allowMic: return tr("Разрешить")
            case .read: return tr("Открыть чат")
            }
        }
    }

    /// Русские ключи и подстановки вместо `%@`; итог и вопрос — в `title` готовым текстом.
    struct Line: Equatable, Sendable {
        var title: String
        var detail = ""
        var titleValue: String?
        var detailValue: String?
        var buttons: [Button] = []

        /// На языке приложения.
        func text(_ tr: (String) -> String) -> (title: String, detail: String) {
            func fill(_ key: String, _ value: String?) -> String { value.map { tr(key).replacingOccurrences(of: "%@", with: $0) } ?? tr(key) }
            return (fill(title, titleValue), detail.isEmpty ? "" : fill(detail, detailValue))
        }
    }

    // MARK: Сроки

    /// Сколько можно отменить сделанное.
    static let undoSeconds: TimeInterval = 10
    /// Сделано несколько дел: список с «Отменить» у каждого.
    static let manySeconds: TimeInterval = 45
    /// Без просьб столько — микрофон выключается сам.
    static let restSeconds: TimeInterval = 3 * 60
    /// Голосовое «да» на вопрос о деньгах и удалении; дальше — только кнопкой.
    static let spokenYesSeconds: TimeInterval = 20
    /// Закрыли, чтобы взглянуть на экран: столько помнится разговор.
    static let resumeSeconds: TimeInterval = 15 * 60
    /// После появления и закрытия место под пальцем не нажимается: двойное касание не должно попасть в чужую кнопку.
    static let shieldSeconds: TimeInterval = 0.6
    /// Примеры фраз на панели — только в первых разговорах.
    static let hintedCalls = 3

    /// Ждём ответа: сначала «Думаю», потом честно — связь слабая, потом — повторить.
    static func waiting(since: Date, now: Date = Date()) -> State { waiting(for: now.timeIntervalSince(since)) }
    static func waiting(for seconds: TimeInterval) -> State { seconds < 8 ? .thinking : .slow(failed: seconds >= 25) }

    /// Открыть тот же разговор, а не «Чем помочь?».
    static func resumes(lastAt: Date?, now: Date = Date()) -> Bool {
        guard let lastAt, now >= lastAt else { return false }
        return now.timeIntervalSince(lastAt) < resumeSeconds
    }

    // MARK: Слова

    /// - Parameters:
    ///   - name: имя помощника; `male` — мужской голос: «Не расслышал».
    ///   - meanwhile: чем занята под итогом (`NikaStage.state(at:)`): «говорю», «слушаю», «думаю».
    static func line(_ state: State, name: String, male: Bool = false, meanwhile: State? = nil) -> Line {
        switch state {
        case .connecting: return Line(title: "Соединяю…")
        case .listening: return Line(title: "Слушаю", detail: "скажите, что ещё")
        case .hearing: return Line(title: "Слышу вас")
        case .thinking: return Line(title: "Думаю")
        case .slow(let failed): return Line(title: "Связь слабая", detail: failed ? "" : "ещё пробую", buttons: failed ? [.again] : [])
        case .speaking: return Line(title: "Говорю", detail: "коснитесь, чтобы перебить")
        case .opening(let text): return Line(title: text)
        case .busy: return Line(title: "Сначала закончите здесь", buttons: [.again])
        case .done(let text, let detail, let undo, let show):
            var line = Line(title: text, detail: detail.isEmpty ? word(meanwhile) : detail)
            if show { line.buttons.append(.show) }
            if undo { line.buttons.append(.undo) }
            return line
        case .deeds(let text, let detail): return Line(title: text, detail: detail, buttons: [.undoAll])
        case .paused(.rest): return Line(title: "Не слушаю", detail: "коснитесь — продолжим")
        case .paused(.muted): return Line(title: "Не слушаю", detail: "микрофон выключен")
        case .paused(.phoneCall): return Line(title: "Пауза", detail: "идёт звонок")
        case .paused(.headphones): return Line(title: "Пауза", detail: "наушники отключены")
        case .paused(.typing): return Line(title: "Чат свёрнут", detail: "коснитесь — вернётесь")
        case .notForMe: return Line(title: "Это вы мне?", detail: "начните с «%@…»", detailValue: name)
        case .unclear(let again):
            return Line(title: male ? "Не расслышал" : "Не расслышала", detail: again ? "говорите ближе к телефону" : "повторите громче", buttons: again ? [.write] : [])
        case .offline: return Line(title: "Нет интернета", detail: "простые просьбы пойму")
        case .aiOff: return Line(title: "ИИ выключен", detail: "простые просьбы пойму", buttons: [.turnOnAI])
        case .credits(let need, let have):
            guard let need else { return Line(title: "Кредиты кончились", detail: "простые просьбы пойму", buttons: [.topUp]) }
            return Line(title: "Нужно: %@", detail: "есть %@", titleValue: need, detailValue: "\(have)", buttons: [.topUp])
        case .price(let question, let button): return Line(title: question, detail: "Делаем?", buttons: [.yes(button), .no("Не надо")])
        case .erase(let question): return Line(title: question, detail: "ждёт вашего ответа", buttons: [.yes("Удалить"), .no("Не надо")])
        case .confirm(let question, let detail, let yes, let no): return Line(title: question, detail: detail.isEmpty ? "ждёт вашего ответа" : detail, buttons: [.yes(yes), .no(no)])
        case .choice(let question, let answers): return Line(title: question, buttons: answers.prefix(4).enumerated().map { .pick($0.offset, $0.element) })
        case .failed(let reason): return Line(title: "Не получилось", detail: reason, buttons: [.again])
        case .micDenied: return Line(title: "Микрофон закрыт", buttons: [.allowMic, .write])
        case .micBusy: return Line(title: "Микрофон занят", detail: "идёт звонок", buttons: [.write])
        case .cameraDenied: return Line(title: "Камера закрыта", detail: "или возьмите фото из галереи", buttons: [.allowMic])
        case .silent(let why): return Line(title: "Ответ — в чате", detail: why, buttons: [.read])
        }
    }

    /// Мелкая строка под итогом: видно, слушает ли она, даже когда крупно — «Записала 20 000 ₽».
    private static func word(_ state: State?) -> String {
        switch state {
        case .speaking?: "говорю"
        case .listening?, .hearing?: "слушаю"
        case .thinking?, .slow?: "думаю"
        case .paused?: "не слушаю"
        default: ""
        }
    }
}

// MARK: - Итог в три‑четыре слова

extension NikaCall {
    /// «Напомню завтра в 9:00: Позвонить плиточнику» → крупно срок, мелко дело. Без двоеточия — всё крупно.
    static func split(_ text: String) -> (title: String, detail: String) {
        for mark in [": ", "："] {
            guard let at = text.range(of: mark) else { continue }
            let title = String(text[..<at.lowerBound]), detail = String(text[at.upperBound...])
            if !title.isEmpty, !detail.isEmpty { return (title, detail) }
        }
        return (text, "")
    }

    /// Число, ради которого спросили: «Потрачено 412 000 рублей из 1 200 000» → «412 000 ₽», «из 1 200 000 ₽». Чисел с единицей
    /// больше двух — какое из них главное, не гадаем: nil.
    static func figure(_ said: String, tr: (String) -> String) -> (title: String, detail: String)? {
        let number = #"\d(?:[\d \u00A0\u202F.,]*\d)?"#, unit = #"₽|руб(?:\.|лей|ля|ль)?|€|\$|₸|元|м²|кв\. ?м|%"#
        guard let search = try? NSRegularExpression(pattern: "(\(number))(?: |\u{00A0})?(\(unit))"),
              let whole = try? NSRegularExpression(pattern: "^,? ?(?:из|of|de|共) (\(number))") else { return nil }
        let text = said as NSString
        let hits = search.matches(in: said, range: NSRange(location: 0, length: text.length))
        guard let first = hits.first, hits.count <= 2 else { return nil }
        func short(_ unit: String) -> String { unit.hasPrefix("руб") ? "₽" : unit.hasPrefix("кв") ? "м²" : unit }
        let sign = short(text.substring(with: first.range(at: 2)))
        func value(_ range: NSRange, _ sign: String) -> String { text.substring(with: range) + (sign == "%" ? "%" : " " + sign) }
        let title = value(first.range(at: 1), sign), tail = text.substring(from: NSMaxRange(first.range))
        if let of = whole.firstMatch(in: tail, range: NSRange(location: 0, length: (tail as NSString).length)) {
            let total = (tail as NSString).substring(with: of.range(at: 1))
            return (title, tr("из %@").replacingOccurrences(of: "%@", with: sign == "%" ? total + "%" : total + " " + sign))
        }
        return hits.count == 1 ? (title, "") : nil
    }
}

// MARK: - «Открыла приёмку»

extension AppGuide {
    /// Экран ещё едет: «Открываю приёмку».
    static func opening(_ ru: String, tr: (String) -> String) -> String {
        let shown = tr(ru)
        guard shown == ru else { return tr("Открываю: %@").replacingOccurrences(of: "%@", with: shown) }
        return "Открываю" + opened(ru, male: true) { $0 }.dropFirst("Открыл".count)
    }

    /// «Открыла приёмку», «Открыл «Проверить смету мастера»» — имя места (русский ключ) словами.
    static func opened(_ ru: String, male: Bool, tr: (String) -> String) -> String {
        let shown = tr(ru)
        guard shown == ru else { return tr(male ? "Открыл: %@" : "Открыла: %@").replacingOccurrences(of: "%@", with: shown) }
        let verb = male ? "Открыл" : "Открыла"
        guard !isPhrase(ru) else { return "\(verb) «\(ru)»" }
        let name = accusative(ru)
        // «Siri», «3D», «Ника» — имена: остаются с большой буквы.
        let keep = ru.hasPrefix("Siri") || ru.hasPrefix("3D") || ru == "Ника"
        return "\(verb) " + (keep ? name : name.prefix(1).lowercased() + name.dropFirst())
    }

    /// Что сделала Ника — для плашки: «Открыла приёмку», «Вот: Гостиная»; у места без своего входа — то, что открылось на самом
    /// деле: «Открыла «Мастера»». nil — команда не об экране: у трат, задач и правок студии свой итог.
    static func opened(_ command: AssistantCommand, male: Bool, tr: (String) -> String) -> String? {
        func text(_ ru: String) -> String { opened(ru, male: male, tr: tr) }
        switch command {
        case .openTab(let tab):
            let own = shown(tab, tr)
            return own == name(tab).ru ? (male ? "Открыл" : "Открыла") + " «\(own)»" : tr(male ? "Открыл: %@" : "Открыла: %@").replacingOccurrences(of: "%@", with: own)
        case .openFeature(let id): return place(id).map { text($0.ru) }
        case .openRoom(let room, _): return tr("Вот: %@").replacingOccurrences(of: "%@", with: AssistantVocabulary.roomTitle(room) ?? room)
        case .openStudio: return tr("Вот студия")
        case .openDemo: return tr("Вот: %@").replacingOccurrences(of: "%@", with: tr("Дом в соснах"))
        case .calculator: return text("Калькуляторы")
        case .stores: return text("Магазины рядом")
        case .help: return text("Помощь и видеоуроки")
        case .support: return text("Написать нам")
        default: return nil
        }
    }

    /// Имя — просьба или обстоятельство, а не предмет: «Проверить смету мастера», «По размерам», «Из файла».
    static func isPhrase(_ name: String) -> Bool {
        if name.hasSuffix("?") { return true }
        let first = (name.components(separatedBy: " ").first ?? "").lowercased()
        if ["по", "из", "на", "для", "откуда", "сколько", "найти", "обвести"].contains(first) { return true }
        return first.hasSuffix("ть") && !["площадь", "помощь"].contains(first)
    }
}
