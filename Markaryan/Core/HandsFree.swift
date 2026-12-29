import Foundation

// MARK: - «Руки заняты»: дело по шагам голосом
// Руки в клее — телефон слушает «дальше», «назад», «повтори» и сам ведёт время. Шаги общие: сколько воды и сколько ждать, всегда
// пишет производитель на мешке или банке. Проверка — Tests/Room.

enum HandsFree {
    struct Step: Equatable, Sendable {
        /// Русские ключи.
        let title: String
        let text: String
        /// Сколько ждать или мешать, с; nil — без времени.
        var seconds: Int?
    }

    struct Guide: Equatable, Identifiable, Sendable {
        let id: String
        /// Русские ключи.
        let title: String
        let note: String
        /// Ролик `shelf-<clip>`.
        let clip: String
        let steps: [Step]
    }

    static func guide(_ id: String) -> Guide? { all.first { $0.id == id } }

    static let all: [Guide] = [
        Guide(id: "tiles", title: "Положить плитку", note: "замес, гребёнка, крестики", clip: "tiles", steps: [
            Step(title: "Замесить клей", text: "Сначала вода, потом порошок: сколько — написано на мешке. Мешайте три минуты.", seconds: 180),
            Step(title: "Дать постоять", text: "Пять минут, потом перемешайте ещё раз. Воду больше не доливайте.", seconds: 300),
            Step(title: "Нанести гребёнкой", text: "На пол и тонким слоем на саму плитку. Клея — на две‑три плитки: дальше он подсыхает."),
            Step(title: "Положить и прижать", text: "Сдвиньте плитку поперёк борозд, поставьте крестики и проверьте уровнем."),
            Step(title: "Убрать лишнее", text: "Клей из швов — сразу, пока мягкий. Ходить и затирать — когда разрешит мешок, обычно через сутки."),
        ]),
        Guide(id: "grout", title: "Затереть швы", note: "замес, втереть, смыть", clip: "count", steps: [
            Step(title: "Очистить швы", text: "Уберите крестики, крошки клея и пыль. Швы — чистые и сухие."),
            Step(title: "Замесить затирку", text: "Вода, потом порошок — по пачке. Мешайте три минуты, комков быть не должно.", seconds: 180),
            Step(title: "Дать постоять", text: "Пять минут, потом перемешайте ещё раз.", seconds: 300),
            Step(title: "Втереть", text: "Резиновым шпателем наискосок к шву, до полного шва. Берите по квадратному метру."),
            Step(title: "Подождать", text: "Затирка должна схватиться: станет матовой. Обычно пятнадцать минут.", seconds: 900),
            Step(title: "Смыть", text: "Чуть влажной губкой, не вымывая швы. Когда высохнет, налёт уберите сухой тряпкой."),
        ]),
        Guide(id: "paint", title: "Покрасить стену", note: "углы, валик, второй слой", clip: "roller", steps: [
            Step(title: "Проверить стену", text: "Проведите ладонью: не пачкает — грунт высох, можно красить."),
            Step(title: "Перемешать краску", text: "Две минуты до самого дна. Банок несколько — слейте в одно ведро, чтобы цвет был один.", seconds: 120),
            Step(title: "Пройти углы кистью", text: "Полоса пять сантиметров у потолка, плинтуса и в углах."),
            Step(title: "Красить валиком", text: "Сверху вниз, полосами внахлёст. Не останавливайтесь посреди стены: край высохнет и будет виден."),
            Step(title: "Второй слой", text: "Когда первый высохнет: сколько ждать — на банке, обычно от двух часов."),
        ]),
        Guide(id: "floor", title: "Залить ровный пол", note: "замес, залить, прокатать", clip: "screed", steps: [
            Step(title: "Подготовить", text: "Пол чистый и загрунтован, грунт высох. Закройте окна: сквозняк даёт трещины."),
            Step(title: "Замесить", text: "Сначала вода, потом смесь — по мешку. Мешайте три минуты.", seconds: 180),
            Step(title: "Дать постоять", text: "Три минуты, потом перемешайте ещё раз.", seconds: 180),
            Step(title: "Залить", text: "Полосами от дальней стены к двери. Следующее ведро — сразу, пока край не схватился."),
            Step(title: "Прокатать", text: "Игольчатым валиком, чтобы вышли пузыри. Успейте за пятнадцать минут.", seconds: 900),
            Step(title: "Не трогать", text: "Окна не открывать, тёплый пол не включать. Когда ходить — написано на мешке."),
        ]),
        Guide(id: "wallpaper", title: "Поклеить обои", note: "отвес, клей, разгладить", clip: "finish", steps: [
            Step(title: "Провести линию", text: "По уровню, на ширину полотна от угла. По ней ляжет первое полотно."),
            Step(title: "Нанести клей", text: "На стену или на полотно — как написано на рулоне. Углы и края промажьте кистью."),
            Step(title: "Дать впитаться", text: "Бумажным обоям — пять минут, сложив полотно клеем внутрь. Флизелиновым ждать не нужно.", seconds: 300),
            Step(title: "Приклеить", text: "Сверху по линии, потом разгладьте от середины к краям, выгоняя воздух."),
            Step(title: "Подрезать", text: "Острым ножом по шпателю у потолка и плинтуса. Клей с лица сотрите сразу."),
            Step(title: "Дать высохнуть", text: "Сутки не открывайте окна и не прибавляйте отопление: на сквозняке полотна разойдутся."),
        ]),
        Guide(id: "leak", title: "Потекла вода", note: "что сделать по порядку", clip: "hammer", steps: [
            Step(title: "Перекройте воду", text: "Кран на вводе — обычно у счётчика. Рычаг поперёк трубы или вентиль по часовой до упора."),
            Step(title: "Выключите свет", text: "Если вода рядом с розетками или щитком, выключите ввод в щитке. По воде к щитку не ходите."),
            Step(title: "Снимите на видео", text: "Откуда течёт и что намокло: понадобится мастеру, соседям и страховой."),
            Step(title: "Позвоните", text: "Не перекрывается или течёт сверху — в аварийную службу дома."),
            Step(title: "Соберите воду", text: "Тряпки и ведро, коврики и мебель — в сухое. Мастера найдёте в «Найти мастера»."),
        ]),
    ]

    // MARK: Что сказали

    enum Command: Equatable, Sendable { case next, back, again, timer, stop }

    /// Слова целиком: «подальше» и «against» — не команды; с «*» — по началу слова; из двух слов — подряд.
    private static let words: [(Command, [String])] = [
        (.stop, ["стоп", "хватит", "закончи", "закончить", "закрой", "stop", "finish", "quit", "basta", "termina"]),
        (.back, ["назад", "вернись", "предыдущ*", "back", "previous", "atrás", "atras", "anterior"]),
        (.again, ["повтор*", "еще раз", "расслыш*", "repeat", "again", "repite", "repita", "otra vez"]),
        (.timer, ["таймер*", "засек*", "засечь", "время пошло", "timer", "temporizador", "cronómetro", "cronometro"]),
        (.next, ["дальше", "далее", "следующ*", "готово", "сделал", "сделала", "сделали", "закончил", "закончила", "закончили", "next", "done", "ready", "finished",
                 "siguiente", "listo", "lista", "terminado", "hecho"]),
    ]
    /// Иероглифы пишут слитно: ищем внутри фразы.
    private static let glyphs: [(Command, [String])] = [(.back, ["上一步", "返回"]), (.again, ["重复", "再说"]), (.timer, ["计时"]), (.next, ["下一步", "好了"])]
    /// С чем «стоп» — всё ещё просто «стоп»: «ну всё, хватит». «Клея не хватит» — разговор, и дело от него не заканчивается.
    private static let around: Set<String> = ["ну", "все", "ладно", "ника", "пожалуйста", "спасибо", "ok", "okay", "now", "please", "ya", "por", "favor"]

    /// Команда в новых словах; несколько — важна последняя. Незнакомое и «ещё не готово» — nil: разговор рядом шагов не листает.
    static func command(_ said: String) -> Command? {
        let text = said.lowercased().replacingOccurrences(of: "ё", with: "е"), all = text.split { !$0.isLetter }.map(String.init)
        func command(at index: Int) -> Command? {
            let word = all[index], pair = index > 0 ? all[index - 1] + " " + word : ""
            return words.first { $0.1.contains { $0 == word || $0 == pair || $0.last == "*" && word.hasPrefix($0.dropLast()) } }?.0
        }
        var last: Command?
        for index in all.indices {
            guard let found = command(at: index) else { continue }
            let before = all[max(0, index - 2)..<index].joined(separator: " ")
            let denied = ["не", "not"].contains(all[max(0, index - 1)]) || ["не надо", "не нужно", "not yet", "isn t", "no está", "no esta"].contains(before)
            // «Не расслышал» — просьба повторить, хоть и с «не».
            if denied, !all[index].hasPrefix("расслыш") { continue }
            if found == .stop, !all.allSatisfy({ word in around.contains(word) || words[0].1.contains(word) }) { continue }
            last = found
        }
        if let last { return last }
        if ["停", "停止", "停下", "结束", "结束吧"].contains(all.joined()) { return .stop }
        var best: (command: Command, at: String.Index)?
        for (command, list) in glyphs {
            for word in list {
                guard let range = text.range(of: word, options: .backwards), best.map({ range.lowerBound > $0.at }) ?? true else { continue }
                if range.lowerBound > text.startIndex, "没不".contains(text[text.index(before: range.lowerBound)]) { continue }
                best = (command, range.lowerBound)
            }
        }
        return best?.command
    }

    /// «3:00», «0:07».
    static func clock(_ seconds: Int) -> String {
        let left = max(0, seconds)
        return "\(left / 60):" + (left % 60 < 10 ? "0" : "") + "\(left % 60)"
    }
}

/// Где стоим: шаг и сколько осталось на часах.
struct HandsFreeRun: Equatable, Sendable {
    let guide: HandsFree.Guide
    private(set) var index = 0
    /// Когда зазвенит; nil — часы стоят.
    private(set) var ends: Date?
    private(set) var finished = false

    init(_ guide: HandsFree.Guide) { self.guide = guide }
    /// С места, где остановились.
    init(_ guide: HandsFree.Guide, index: Int, ends: Date?) {
        self.guide = guide
        self.index = min(max(0, index), guide.steps.count - 1)
        self.ends = ends
    }
    var saved: HandsFreeSaved { HandsFreeSaved(guide: guide.id, index: index, ends: ends, at: Date()) }

    var step: HandsFree.Step { guide.steps[index] }
    var isLast: Bool { index == guide.steps.count - 1 }

    func left(now: Date = Date()) -> Int? {
        guard let seconds = step.seconds else { return nil }
        guard let ends else { return seconds }
        return max(0, Int(ends.timeIntervalSince(now).rounded(.up)))
    }

    /// Часы дошли до нуля: сказать один раз.
    mutating func rings(now: Date = Date()) -> Bool {
        guard let ends, ends <= now else { return false }
        self.ends = nil
        return true
    }

    /// true — что‑то изменилось.
    @discardableResult
    mutating func apply(_ command: HandsFree.Command, now: Date = Date()) -> Bool {
        switch command {
        case .next:
            if isLast { finished = true } else { index += 1; ends = nil }
        case .back:
            guard index > 0 else { return false }
            index -= 1
            ends = nil
        case .timer:
            guard let seconds = step.seconds else { return false }
            // «Ещё столько же» после звонка — те же часы заново: при закрытом приложении отметить, что они отзвенели, было некому.
            ends = ends.map { $0 > now } == true ? nil : now.addingTimeInterval(Double(seconds))
        case .again: return true
        case .stop: finished = true
        }
        return true
    }
}
