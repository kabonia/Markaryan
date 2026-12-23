import Foundation

// MARK: - Две строки под суммой готовой сметы: откуда цены и чего в ней нет
// Чистый Foundation (Tests/RepairQuote/Doc). Показывать сразу под итогом, а не на последней вкладке.

extension DocEstimateResult {
    /// Сколько цен — предложения вашего города, а не средние: 48 из 60. Свои цены не в счёт — они отмечены в строках.
    var realPrices: (real: Int, total: Int) {
        if let real = prices?.real, let total = prices?.total, total > 0 { return (min(max(real, 0), total), total) }
        let all = sections.flatMap(\.items).compactMap(\.price) + materials.compactMap(\.price)
        let priced = all.filter { $0.hasPrice && $0.own != true }
        return (isGuidePrices ? 0 : priced.filter { $0.estimated != true }.count, priced.count)
    }

    /// «Цены города: 48 из 60 позиций, остальные примерные · декабрь 2026»; быстрый расчёт — «Цены: Воронеж · работы на 20 %
    /// дешевле, чем в Москве» (уже переведено).
    func pricesText(locale: Locale = DocEstimateResult.appLocale) -> String {
        if isGuidePrices, let labor = prices?.labor { return RegionPriceFactor.label(city: city, labor: labor) }
        // Без города сервер считает по Москве — говорим то же, что и быстрый расчёт.
        if isGuidePrices || !PriceCity(city: city).isChosen { return PriceCity(city: city).note }
        let count = realPrices
        let text: String
        if count.real == 0 {
            text = PriceText.tr("Цены примерные")
        } else if let near = nearestCity {
            text = count.real == count.total ? String(format: PriceText.tr("Цены ближайшего города (%@): все позиции (%lld)"), PriceText.tr(near), count.total)
                : String(format: PriceText.tr("Цены ближайшего города (%@): %lld из %lld позиций, остальные примерные"), PriceText.tr(near), count.real, count.total)
        } else if count.real == count.total {
            text = String(format: PriceText.tr("Цены города: все позиции (%lld)"), count.total)
        } else {
            text = String(format: PriceText.tr("Цены города: %lld из %lld позиций, остальные примерные"), count.real, count.total)
        }
        // Своих цен у сервера не нашлось — и обновлять было нечего: сегодняшний месяц здесь был бы неправдой.
        return [text, Self.month(prices.map { $0.updatedAt ?? "" } ?? createdAt, locale: locale)].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Прайса своего города у сервера ещё нет, и он взял ближайший — его название; nil — цены свои.
    private var nearestCity: String? {
        guard let near = prices?.city, PriceCity(city: near).isChosen, RegionPriceFactor.key(near) != RegionPriceFactor.key(city) else { return nil }
        return near
    }

    /// Чего в сумме нет (уже переведено): у дома — по его анкете, у остальных — из примечания сметы («Не вошло: …», «Не входит: …»).
    /// Ничего не сказано или сказано на полстраницы — nil: длинное читают на вкладке «Источники».
    func missingText(_ saved: SavedEstimate) -> String? {
        if saved.own == .house, let form = OwnEstimate.form(HouseParams.self, from: saved.answers) { return form.missingText }
        guard let note = assumptions?.first(where: { $0.hasPrefix("Не вошло: ") || $0.hasPrefix("Не входит: ") }), note.count <= 180 else { return nil }
        if saved.own == .repair, let text = RepairQuote.missingText(RepairQuote.missing(inNote: note)) { return text }
        return PriceText.tr(note.hasSuffix(".") ? String(note.dropLast()) : note)
    }

    /// Язык приложения, а не телефона: на русском экране месяц тоже русский.
    static var appLocale: Locale { Locale(identifier: Bundle.main.preferredLocalizations.first ?? "ru") }

    /// «2026-12-22T10:00:00Z» → «декабрь 2026»; не дата — пусто.
    static func month(_ iso: String, locale: Locale) -> String {
        let parts = iso.prefix(7).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, parts[0] > 2000, (1...12).contains(parts[1]) else { return "" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        // Середина месяца: в любом часовом поясе — тот же месяц.
        guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: 15)) else { return "" }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        // По‑русски — без «г.» в конце.
        if locale.identifier.hasPrefix("ru") { formatter.dateFormat = "LLLL yyyy" } else { formatter.setLocalizedDateFormatFromTemplate("yMMMM") }
        return formatter.string(from: date)
    }
}
