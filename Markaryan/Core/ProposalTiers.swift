import Foundation

// MARK: - «Три цены на выбор»: просто, хорошо, дорого
//
// Одним нажатием из той же сметы — три предложения. Работы и объёмы одни и те же, меняются только материалы: их цену берём из самой
// сметы (нижняя, обычная и верхняя цена рынка по каждой строке). Разброса у строки нет — цена остаётся прежней: ничего не
// придумываем. Нет его нигде — вариантов не предлагаем. Только Foundation: проверяется Tests/Proposal.

enum ProposalTier: String, Codable, CaseIterable, Identifiable, Sendable {
    case simple, good, rich
    var id: String { rawValue }

    /// Русские ключи.
    var title: String {
        switch self {
        case .simple: return "Просто"
        case .good: return "Хорошо"
        case .rich: return "Дорого"
        }
    }

    var note: String {
        switch self {
        case .simple: return "те же работы, материалы попроще"
        case .good: return "материалы среднего класса"
        case .rich: return "те же работы, материалы лучшие"
        }
    }
}

enum ProposalTiers {
    /// Разница меньше трёх процентов — это не выбор.
    static let least = 0.03

    /// Смета с материалами этого уровня; итоги, доставка и налог — по тем же правилам, что и правки предложения.
    static func apply(_ tier: ProposalTier, to base: DocEstimateResult) -> DocEstimateResult {
        guard tier != .good else { return base }
        var r = base, delta = 0.0
        for s in r.sections.indices {
            var changed = 0.0
            for i in r.sections[s].items.indices {
                var work = r.sections[s].items[i], sum = 0.0
                for m in work.materials.indices {
                    let k = factor(work.materials[m].price, tier)
                    guard abs(k - 1) > 1e-9 else { continue }
                    let old = work.materials[m].sum ?? 0
                    work.materials[m].sum = work.materials[m].sum.map { $0 * k }
                    work.materials[m].price?.typical *= k
                    sum += old * (k - 1)
                }
                work.sum = work.sum.map { $0 + sum }
                changed += sum
                r.sections[s].items[i] = work
            }
            r.sections[s].materials.typical = max(0, r.sections[s].materials.typical + changed)
            delta += changed
        }
        r.totals = totals(base, materials: delta)
        return r
    }

    /// Есть ли из чего выбирать: у материалов в смете указан разброс цен.
    static func options(_ base: DocEstimateResult) -> [(tier: ProposalTier, result: DocEstimateResult)] {
        let middle = base.totals.typical.total
        guard middle > 0 else { return [] }
        return ProposalTier.allCases.compactMap { tier in
            let result = apply(tier, to: base), total = result.totals.typical.total
            return tier == .good || abs(total - middle) >= middle * least ? (tier, result) : nil
        }
    }

    /// Цена строки в этом уровне относительно обычной. Своя цена и цена выбранного товара разброса не имеют — остаются.
    private static func factor(_ price: DocPrice?, _ tier: ProposalTier) -> Double {
        guard let price, price.hasPrice, price.own != true, price.typical > 0 else { return 1 }
        let value = tier == .simple ? price.low : price.high
        // Опечатка поиска в десять раз — не «дорого».
        guard value > 0, value.isFinite, tier == .simple ? value <= price.typical : value >= price.typical else { return 1 }
        return min(max(value / price.typical, 0.4), 2.5)
    }

    private static func totals(_ base: DocEstimateResult, materials delta: Double) -> DocEstimateResult.Totals {
        let t = base.totals.typical
        func kop(_ x: Double) -> Double { (x * 100).rounded() / 100 }
        let gross = base.materialsNetOfVAT ? delta / (1 + base.taxRate(.vatOnTop) / 100) : delta
        let goods = max(0, t.materials + gross)
        let delivery = (base.options?.deliveryAsPercent ?? true) && t.materials > 0.5 ? t.delivery * goods / t.materials : t.delivery
        let parts0 = t.works + t.materials + t.machines + t.delivery, parts = t.works + goods + t.machines + delivery
        let reserve = parts0 > 0.5 ? t.contingency * parts / parts0 : t.contingency
        let subtotal0 = t.subtotal > 0.5 ? t.subtotal : t.total - t.vat
        let subtotal = max(0, subtotal0 + parts + reserve - parts0 - t.contingency)
        let vat = subtotal0 > 0.5 ? t.vat * subtotal / subtotal0 : t.vat
        let out = DocTotals(works: t.works, materials: kop(goods), machines: t.machines, delivery: kop(delivery), contingency: kop(reserve),
                            subtotal: kop(subtotal), vat: kop(vat), total: kop(subtotal) + kop(vat))
        return .init(typical: out, low: out, high: out)
    }
}

// MARK: - Предложение ссылкой: что уходит на страницу и что приходит обратно

/// Что о предложении говорит сервер: открывали ли, где задержались, что выбрали и подписали.
struct ProposalState: Codable, Hashable {
    struct Signed: Codable, Hashable {
        var name: String
        var at: Date
        var option: Int
        var total: Double
    }

    var opens = 0
    var openedAt: Date?
    var seconds = 0
    /// Где дольше всего: model, price, terms, sign.
    var place: String?
    var choice: Int?
    var signed: Signed?
    /// Копия с двумя подписями уже лежит на странице.
    var copy = false

    init(opens: Int = 0, openedAt: Date? = nil, seconds: Int = 0, place: String? = nil, choice: Int? = nil, signed: Signed? = nil, copy: Bool = false) {
        self.opens = opens; self.openedAt = openedAt; self.seconds = seconds; self.place = place; self.choice = choice; self.signed = signed; self.copy = copy
    }

}

extension ProposalState {
    /// Из ответа сервера; чего нет — по умолчанию.
    init?(json: [String: Any]) {
        guard json["id"] is String else { return nil }
        self.init()
        opens = (json["opens"] as? NSNumber)?.intValue ?? 0
        openedAt = Self.date(json["openedAt"])
        seconds = (json["seconds"] as? NSNumber)?.intValue ?? 0
        place = json["place"] as? String
        choice = (json["choice"] as? NSNumber)?.intValue
        copy = json["copy"] as? Bool ?? false
        if let sign = json["signed"] as? [String: Any], let at = Self.date(sign["at"]) {
            signed = Signed(name: sign["name"] as? String ?? "", at: at, option: (sign["option"] as? NSNumber)?.intValue ?? 0, total: (sign["total"] as? NSNumber)?.doubleValue ?? 0)
        }
    }

    private static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

}

// MARK: - Ссылка и подписи у выданного

/// Страница предложения: адрес, до какого дня открывается и что на ней сделал заказчик.
struct ProposalLink: Codable, Hashable {
    var id: String
    var url: String
    var until: Date?
    /// Метка, по которой ссылку закрывают раньше срока.
    var key: String?
    /// Какие цены на странице, по порядку; пусто — одна.
    var tiers: [ProposalTier] = []
    var state = ProposalState()
    /// Отпечаток того, что на странице: не поменялся — вторую такую же не делаем.
    var mark: String?
    /// До какого дня действует цена: после него страницу не подписать.
    var validTo: Date?
    /// Метки прежних страниц под этим номером, которые ещё не закрылись.
    var old: [String]?

    /// Уже не открывается.
    func isOver(_ now: Date = Date()) -> Bool { until.map { $0 < now } ?? false }
    /// Какой вариант подписал заказчик; nil — цена была одна или ещё не подписал.
    var signedTier: ProposalTier? { state.signed.flatMap { tiers.indices.contains($0.option) ? tiers[$0.option] : nil } }
    /// Заказчик подписал, а второй подписи и копии ещё нет.
    var waitsForMaker: Bool { state.signed != nil && !state.copy }
}

/// Подписи пальцем: рисунки лежат файлами рядом с PDF.
struct ProposalSigns: Codable, Hashable {
    struct Sign: Codable, Hashable {
        var file: String
        var name: String
        var at: Date
    }
    var maker: Sign?
    var client: Sign?
}

enum ProposalPageBody {
    /// Тело запроса `v1/share/proposal`. `options` — варианты цены с их сметами, `best` — какой отмечен сразу. `tr` — перевод слов
    /// приложения: заказчик читает страницу на языке, на котором её сделали.
    static func make(_ options: [(tier: ProposalTier?, result: DocEstimateResult)], details: ProposalDetails, maker: (name: String, phone: String, about: String),
                     warranty: String, payText: String, validityDays: Int, best: Int, now: Date = Date(), tr: (String) -> String, day: (Date) -> String) -> [String: Any] {
        guard let first = options.first?.result else { return [:] }
        let list = options.map { tier, result -> [String: Any] in
            let total = result.totals.typical.total
            var sections = result.sections.filter { $0.total >= 1 }.map { ["title": tr($0.title), "sum": $0.total.rounded()] as [String: Any] }
            let rest = total - result.sections.reduce(0) { $0 + $1.total }
            if abs(rest) >= 1 { sections.append(["title": tr("Доставка, запас и налоги"), "sum": rest.rounded()]) }
            let amounts = PaymentStage.amounts(details.paymentStages, total: total)
            let pays = zip(details.paymentStages, amounts).map { stage, sum -> [String: Any] in
                ["title": tr(stage.title), "note": stage.condition.isEmpty ? "" : tr(stage.condition), "sum": sum]
            }
            return ["title": tier.map { tr($0.title) } ?? tr("Цена"), "note": tier.map { tr($0.note) } ?? "", "total": total.rounded(), "sections": sections, "pays": pays]
        }
        var body: [String: Any] = ["number": details.number, "title": tr(first.title), "client": details.client, "city": first.city, "options": list, "best": best]
        body["maker"] = ["name": maker.name, "phone": maker.phone, "about": maker.about]
        var term = details.term.trimmingCharacters(in: .whitespacesAndNewlines)
        if let schedule = details.schedule, let start = schedule.spans().map(\.from).min() {
            body["start"] = day(start)
            if term.isEmpty { term = String(format: tr("от %lld до %lld раб. дн."), schedule.workDays, schedule.workDaysLate) }
        }
        body["term"] = term
        let valid = Calendar.current.date(byAdding: .day, value: max(1, validityDays), to: now) ?? now
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        body["until"] = format.string(from: valid)
        body["terms"] = ([warranty] + (details.paymentStages.isEmpty ? [payText] : [])).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        body["notes"] = details.includeNotes ? Array(first.clientNotes.prefix(12)) : []
        return body
    }
}
