import Foundation

// MARK: - «Руки заняты»: вопросы на ходу — «какой шов?», «сколько осталось?», «сколько воды?»
// Отвечает сам телефон: из шага, часов и того, что записано о комнате. Чего не знает — так и говорит: выдумывать размер шва или воду
// нельзя, их пишет мешок. Проверка — Tests/Room.

extension HandsFree {
    enum Question: String, Equatable, Sendable, CaseIterable { case joint, water, count, left, then, whichStep }

    /// Что известно о месте работы: плитка из дизайна или расчёта комнаты.
    struct Facts: Equatable, Sendable {
        /// Название комнаты — на языке человека.
        var room = ""
        /// Размер плитки, см.
        var tile: (width: Int, height: Int)?
        /// Сколько плиток на стены, без запаса; nil — не знаем.
        var tiles: Int?

        static func == (a: Facts, b: Facts) -> Bool { a.room == b.room && a.tiles == b.tiles && a.tile?.width == b.tile?.width && a.tile?.height == b.tile?.height }
        init(room: String = "", tile: (width: Int, height: Int)? = nil, tiles: Int? = nil) { self.room = room; self.tile = tile; self.tiles = tiles }
    }

    /// Точные обороты: «что дальше» — вопрос, а просто «дальше» — команда.
    private static let asks: [(Question, [String])] = [
        (.count, ["сколько плит", "сколько нужно плит", "сколько рулон", "how many tiles", "cuántas baldosas", "cuántos azulejos", "多少块", "几块"]),
        (.water, ["сколько воды", "сколько лить", "how much water", "cuánta agua", "cuanta agua", "多少水"]),
        (.joint, ["какой шов", "какие швы", "ширина шва", "шов какой", "сколько шов", "какие крестики", "what joint", "which joint", "grout width", "joint width", "qué junta", "que junta", "ancho de junta", "什么缝", "缝多宽", "多宽"]),
        (.left, ["сколько осталось", "сколько ещё", "сколько еще", "долго ещё", "долго еще", "когда закончу", "how long", "how much left", "how much longer", "time left", "cuánto queda", "cuanto queda", "cuánto falta", "cuanto falta", "还剩", "还要多久"]),
        (.then, ["что дальше", "что потом", "что будет дальше", "а потом что", "what's next", "what is next", "qué sigue", "que sigue", "接下来"]),
        (.whichStep, ["какой шаг", "где мы", "на чём остановились", "на чем остановились", "which step", "what step", "where are we", "qué paso", "que paso", "第几步"]),
    ]

    static func question(_ said: String) -> Question? {
        let text = said.lowercased()
        var best: (question: Question, at: String.Index)?
        for (question, list) in asks {
            for word in list {
                guard let range = text.range(of: word, options: .backwards) else { continue }
                if best == nil || range.lowerBound > best!.at { best = (question, range.lowerBound) }
            }
        }
        return best?.question
    }

    /// Похоже на вопрос, но мы его не знаем: сказать об этом, а не молчать.
    static func isAsking(_ said: String) -> Bool {
        let words = said.lowercased().split { !$0.isLetter }.map(String.init)
        guard words.count >= 2 else { return said.contains("多少") || said.contains("什么") }
        return ["сколько", "какой", "какая", "какие", "каким", "зачем", "почему", "how", "what", "which", "why", "cuánto", "cuánta", "qué", "cuál"].contains { words.contains($0) }
    }

    /// Ответ — целой фразой, вслух. `tr` — перевод русского ключа.
    static func answer(_ question: Question, _ run: HandsFreeRun, facts: Facts = Facts(), now: Date = Date(), tr: (String) -> String) -> String {
        switch question {
        case .joint:
            guard run.guide.id == "tiles" || run.guide.id == "grout" else { return tr("В этом деле швов нет.") }
            return tr("Обычно два миллиметра на стене и три на полу. Точно скажут ваши крестики: какой толщины взяли, такой и шов.")
        case .water: return tr("Сколько воды, написано на мешке: у каждой смеси своё. Лейте воду первой, порошок потом.")
        case .count:
            // Плитку считаем только в деле с плиткой: рулонов и банок здесь никто не записывал.
            guard run.guide.id == "tiles" || run.guide.id == "grout" else { return tr("Этого не знаю. Скажите «дальше» или «повтори».") }
            guard let tiles = facts.tiles, let size = facts.tile else { return tr("Сколько нужно, не знаю: выберите плитку в дизайне комнаты, и я посчитаю.") }
            return String(format: tr("На стены комнаты «%1$@» — примерно %2$lld плиток %3$lld на %4$lld, без запаса на подрезку."), facts.room, tiles, size.width, size.height)
        case .left:
            let steps = run.guide.steps.count - run.index - 1
            let tail = steps > 0 ? String(format: tr("После этого шагов: %lld."), steps) : tr("Это последний шаг.")
            guard run.ends != nil, let left = run.left(now: now) else { return tail }
            return spoken(left, tr: tr) + " " + tail
        case .then:
            guard !run.isLast else { return tr("Это последний шаг.") }
            return tr("Потом:") + " " + tr(run.guide.steps[run.index + 1].title) + "."
        case .whichStep: return String(format: tr("Шаг %1$lld из %2$lld: %3$@."), run.index + 1, run.guide.steps.count, tr(run.step.title))
        }
    }

    /// «Осталось 2 минуты 10 секунд.»
    static func spoken(_ seconds: Int, tr: (String) -> String) -> String {
        let minutes = seconds / 60, rest = seconds % 60
        if minutes == 0 { return String(format: tr("Осталось секунд: %lld."), rest) }
        return rest == 0 ? String(format: tr("Осталось минут: %lld."), minutes) : String(format: tr("Осталось %1$lld мин %2$lld с."), minutes, rest)
    }
}

/// Дело, которое ведём: пережить выгрузку приложения — кнопка на закрытом экране может поднять его заново.
struct HandsFreeSaved: Codable, Equatable {
    var guide: String
    var index: Int
    var ends: Date?
    var at: Date

    /// Вчерашнее дело не продолжаем: клей уже схватился.
    func run(now: Date = Date()) -> HandsFreeRun? {
        guard now.timeIntervalSince(at) < 6 * 3600, let guide = HandsFree.guide(guide) else { return nil }
        return HandsFreeRun(guide, index: index, ends: ends)
    }
}
