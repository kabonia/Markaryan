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
        /// Сделано, итог — на языке приложения («Открыла приёмку», «Записала 20 000 ₽»); `undo` — можно отменить.
        case done(String, undo: Bool)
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
        /// Не вышло: причина в трёх‑четырёх словах.
        case failed(String)
        case micDenied, micBusy
    }

    enum Button: Equatable, Sendable {
        /// Подпись даёт сам вопрос («Сделать · 4 кредита») или «Удалить».
        case yes(String)
        case no, undo, topUp, turnOnAI, again, write, allowMic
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
    static func waiting(since: Date, now: Date = Date()) -> State {
        let seconds = now.timeIntervalSince(since)
        return seconds < 8 ? .thinking : .slow(failed: seconds >= 25)
    }

    /// Открыть тот же разговор, а не «Чем помочь?».
    static func resumes(lastAt: Date?, now: Date = Date()) -> Bool {
        guard let lastAt, now >= lastAt else { return false }
        return now.timeIntervalSince(lastAt) < resumeSeconds
    }

    // MARK: Слова

    /// - Parameters:
    ///   - name: имя помощника; `male` — мужской голос: «Не расслышал».
    ///   - speaking: голос с итогом ещё звучит.
    static func line(_ state: State, name: String, male: Bool = false, speaking: Bool = false) -> Line {
        switch state {
        case .connecting: return Line(title: "Соединяю…")
        case .listening: return Line(title: "Слушаю", detail: "скажите, что ещё")
        case .hearing: return Line(title: "Слышу вас")
        case .thinking: return Line(title: "Думаю")
        case .slow(let failed): return Line(title: "Связь слабая", detail: failed ? "" : "ещё пробую", buttons: failed ? [.again] : [])
        case .speaking: return Line(title: "Говорю", detail: "коснитесь, чтобы перебить")
        case .done(let text, let undo): return Line(title: text, detail: speaking ? "говорю" : "", buttons: undo ? [.undo] : [])
        case .paused(.rest): return Line(title: "Не слушаю", detail: "коснитесь — продолжим")
        case .paused(.muted): return Line(title: "Не слушаю", detail: "микрофон выключен")
        case .paused(.phoneCall): return Line(title: "Пауза", detail: "идёт звонок")
        case .paused(.headphones): return Line(title: "Пауза", detail: "наушники отключены")
        case .notForMe: return Line(title: "Это вы мне?", detail: "начните с «%@…»", detailValue: name)
        case .unclear(let again):
            return Line(title: male ? "Не расслышал" : "Не расслышала", detail: again ? "говорите ближе к телефону" : "повторите громче", buttons: again ? [.write] : [])
        case .offline: return Line(title: "Нет интернета", detail: "простые просьбы пойму")
        case .aiOff: return Line(title: "ИИ выключен", detail: "простые просьбы пойму", buttons: [.turnOnAI])
        case .credits(let need, let have):
            guard let need else { return Line(title: "Кредиты кончились", buttons: [.topUp]) }
            return Line(title: "Нужно: %@", detail: "есть %@", titleValue: need, detailValue: "\(have)", buttons: [.topUp])
        case .price(let question, let button): return Line(title: question, detail: "Делаем?", buttons: [.yes(button), .no])
        case .erase(let question): return Line(title: question, detail: "ждёт вашего ответа", buttons: [.yes("Удалить"), .no])
        case .failed(let reason): return Line(title: "Не получилось", detail: reason, buttons: [.again])
        case .micDenied: return Line(title: "Микрофон закрыт", buttons: [.allowMic, .write])
        case .micBusy: return Line(title: "Микрофон занят", detail: "идёт звонок", buttons: [.write])
        }
    }
}

// MARK: - «Открыла приёмку»

extension AppGuide {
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
    /// деле: «Открыла работы». nil — команда не об экране: у трат, задач и правок студии свой итог.
    static func opened(_ command: AssistantCommand, male: Bool, tr: (String) -> String) -> String? {
        func text(_ ru: String) -> String { opened(ru, male: male, tr: tr) }
        switch command {
        case .openTab(let tab): return text(name(tab).ru)
        case .openFeature(let id): return place(id).map { text(around(id)?.ru ?? $0.ru) }
        case .openRoom(let room, _): return tr("Вот: %@").replacingOccurrences(of: "%@", with: AssistantVocabulary.roomTitle(room) ?? room)
        case .openStudio: return text("3D‑студия")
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
        let first = (name.components(separatedBy: " ").first ?? "").lowercased()
        if ["по", "из", "на", "для", "откуда", "сколько", "найти", "обвести"].contains(first) { return true }
        return first.hasSuffix("ть") && !["площадь", "помощь"].contains(first)
    }
}
