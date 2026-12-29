import Foundation

/// «Отчёт сообщением»: где мы сейчас и что дальше — текстом, без файлов. Суммы и дневник (в нём чеки и цены из разговоров) —
/// только в отчёте для себя. Только Foundation, проверяется тестами на Linux (Tests/SendKit).
enum ObjectReport {
    struct Input {
        var name: String
        var address = ""
        /// Площадь, как её записал человек: «54».
        var area = ""
        /// Где мы сейчас — теми же словами, что на «Доме»: «Этап 5 из 6 · Ремонт · работ сделано 40 %». Уже переведено.
        var ready = ""
        var stages: [(title: String, done: Bool)] = []
        var budget: [ContractorKit.BudgetLine] = []
        /// Последняя запись дневника: дата — строкой.
        var last: (date: String, text: String)?
        /// Подпись приложения в конце.
        var footer = ""
    }

    static func text(_ input: Input, money: SendMoney, format: (Double) -> String) -> String {
        func tr(_ key: String) -> String { ScreenText.tr(key) }
        var out = [ScreenText.fill("Отчёт по объекту «%@»", input.name)]
        if !input.address.isEmpty { out.append(tr("Адрес") + ": " + input.address) }
        if !input.area.isEmpty { out.append(tr("Площадь") + ": " + input.area + " " + tr("м²")) }
        if !input.ready.isEmpty { out.append(input.ready) }
        if !input.stages.isEmpty { out += ["", tr("Этапы") + ":"] + input.stages.map { ($0.done ? "✓ " : "○ ") + tr($0.title) } }
        let budget = input.budget.filter { $0.planned > 0 || $0.actual > 0 }
        if money == .all && !budget.isEmpty {
            out += ["", tr("Бюджет: запланировано / потрачено")] + budget.map { tr($0.title) + ": " + format($0.planned) + " / " + format($0.actual) }
            out.append(tr("Итого") + ": " + format(budget.reduce(0) { $0 + $1.planned }) + " / " + format(budget.reduce(0) { $0 + $1.actual }))
        }
        if money == .all, let last = input.last, !last.text.isEmpty { out += ["", ScreenText.fill("Последняя запись, %@: %@", last.date, last.text)] }
        if !input.footer.isEmpty { out += ["", input.footer] }
        return out.joined(separator: "\n")
    }
}

// MARK: - Снимки в «Акте скрытых работ»

/// Дата под снимком труб и проводов: важно, когда их сняли, а не когда загрузили.
enum ActPhotos {
    /// По дате съёмки; у снимка без неё — по дате загрузки. Равные даты — в прежнем порядке.
    static func sorted<Photo>(_ photos: [Photo], taken: (Photo) -> Date?, added: (Photo) -> Date) -> [Photo] {
        photos.enumerated().map { (offset: $0.offset, date: taken($0.element) ?? added($0.element), photo: $0.element) }
            .sorted { ($0.date, $0.offset) < ($1.date, $1.offset) }.map(\.photo)
    }

    /// «12 дек. 2026 г.», а если даты съёмки нет — «добавлено 22 дек. 2026 г.»: за дату съёмки загрузку не выдаём. Уже переведено.
    static func date(taken: Date?, added: Date, day: (Date) -> String) -> String {
        taken.map(day) ?? ScreenText.fill("добавлено %@", day(added))
    }
}
