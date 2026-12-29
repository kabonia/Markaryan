import Foundation

// MARK: - Кому какие листы ушли и что с тех пор поменялось
//
// Мастеру отправили шесть листов; потом сдвинули стену, и два из них стали другими. У каждого листа есть отпечаток его содержания:
// по нему видно, какие листы новые, какие поменялись, а каких больше нет, — и отправить можно только их. Чистый Foundation (Tests/Drawings).

/// Отпечаток листа: что на нём нарисовано, без номера, даты и штампа — от соседних листов он не меняется.
enum DrawingPrint {
    /// Счёт отпечатка меняется — меняется и номер: с отпечатками другого счёта нынешние не сравнить.
    static let version = 2

    static func of(_ sheet: DSheet) -> String {
        // Сумма, а не цепочка: порядок линий от запуска к запуску может быть другим, а лист — тот же.
        var sum: UInt64 = hash("\(sheet.kind)|\(sheet.level ?? -1)|\(sheet.place)|\(sheet.scaleText)|\(sheet.paper.name)")
        for view in sheet.views {
            let salt = hash("\(view.name)|\(Int(view.scale.rounded()))")
            for item in view.items { sum = sum &+ (hash(text(item, step: 1)) ^ salt) &* 0x9E37_79B9_7F4A_7C15 }
        }
        for item in sheet.items where item.layer != .titleBlock && item.layer != .frame { sum = sum &+ hash(text(item, step: 0.2)) &* 0x9E37_79B9_7F4A_7C15 }
        return String(sum, radix: 36)
    }

    private static func hash(_ text: String) -> UInt64 {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in text.utf8 { h = (h ^ UInt64(byte)) &* 0x100_0000_01B3 }
        return h
    }

    /// Содержание элемента с точностью до миллиметра натуры.
    private static func text(_ item: DItem, step: Double) -> String {
        func n(_ value: Double) -> String { value.isFinite ? String(Int((value / step).rounded())) : "?" }
        func p(_ point: DPoint) -> String { n(point.x) + "," + n(point.y) }
        let body: String
        switch item.element {
        case .line(let a, let b): body = "l" + [p(a), p(b)].sorted().joined(separator: ";")
        case .polyline(let points, let closed): body = "p\(closed)" + points.map(p).joined(separator: ";")
        case .circle(let c, let r): body = "c" + p(c) + "r" + n(r)
        case .arc(let c, let r, let s, let e): body = "a" + p(c) + "r" + n(r) + "\(Int(s.rounded()))-\(Int(e.rounded()))"
        case .fill(let loops, _): body = "f" + loops.map { $0.map(p).joined(separator: ";") }.joined(separator: "|")
        case .hatch(let hatch): body = "h\(hatch.pattern)" + hatch.loops.map { $0.map(p).joined(separator: ";") }.joined(separator: "|")
        case .text(let t): body = "t" + p(t.position) + t.string
        case .dimension(let d): body = "d" + p(d.p1) + p(d.p2) + p(d.line) + (d.text ?? "")
        case .insert(let i): body = "i" + i.block + p(i.at) + "\(Int(i.rotation.rounded()))" + i.attributes.keys.sorted().map { $0 + (i.attributes[$0] ?? "") }.joined()
        }
        return item.layer.rawValue + body
    }
}

/// Лист и его отпечаток — всё, что нужно, чтобы сравнить.
struct DrawingPrinted: Equatable {
    let entry: DrawingSheetEntry
    let print: String
}

/// Что ушло мастерам из чертежей этого объекта.
struct DrawingHandout: Codable, Equatable {
    struct Sheet: Codable, Equatable {
        var print: String
        /// Как лист назывался — чтобы сказать «этого больше нет».
        var title: String
    }

    struct Sent: Codable, Equatable {
        var date: Date
        /// Лист (`DrawingSheetEntry.id`) → каким он ушёл.
        var sheets: [String: Sheet]
        /// `DrawingPrint.version`; nil — отпечатки считались ещё вместе со штампом.
        var version: Int?
    }

    /// Кому (`SendRecipient.rawValue`) → что у него на руках.
    private(set) var sent: [String: Sent] = [:]

    struct Change: Equatable {
        /// Листы, которые надо отправить: поменялись или появились.
        var fresh: [DrawingSheetEntry] = []
        /// Их у мастера не было совсем.
        var added = 0
        /// Есть у мастера, а в комплекте больше нет.
        var gone: [String] = []
        var isEmpty: Bool { fresh.isEmpty && gone.isEmpty }
    }

    /// «Общие данные» и нормы меняются от любого соседнего листа: сами по себе они не повод беспокоить мастера.
    static func isService(_ entry: DrawingSheetEntry) -> Bool { entry.kind.hasSuffix("general") || entry.kind.hasSuffix("norms") }

    /// Листы набора этого мастера.
    static func own(_ audience: DrawingAudience, _ all: [DrawingPrinted]) -> [DrawingPrinted] { all.filter { audience.includes($0.entry.kind) } }

    /// Что поменялось с прошлой отправки; nil — ему ещё ничего не отправляли или сравнить не с чем.
    func change(_ who: String, _ now: [DrawingPrinted]) -> Change? {
        guard let old = sent[who], old.version == DrawingPrint.version else { return nil }
        var change = Change()
        for sheet in now where !Self.isService(sheet.entry) {
            guard let had = old.sheets[sheet.entry.id] else { change.fresh.append(sheet.entry); change.added += 1; continue }
            if had.print != sheet.print { change.fresh.append(sheet.entry) }
        }
        let ids = Set(now.map(\.entry.id))
        change.gone = old.sheets.filter { !ids.contains($0.key) }.map(\.value.title).sorted()
        return change
    }

    /// Отправили: весь набор или только новые листы — теперь у мастера нынешний комплект.
    mutating func note(_ who: String, _ now: [DrawingPrinted], at date: Date = Date()) {
        sent[who] = Sent(date: date, sheets: Dictionary(now.map { ($0.entry.id, Sheet(print: $0.print, title: $0.entry.title)) }, uniquingKeysWith: { a, _ in a }), version: DrawingPrint.version)
    }

    mutating func forget(_ who: String) { sent[who] = nil }

    /// Поменявшиеся листы у всех, кому отправляли, — без повторов.
    func changed(_ audiences: [(who: String, audience: DrawingAudience)], _ all: [DrawingPrinted]) -> [DrawingSheetEntry] {
        var seen = Set<String>(), out: [DrawingSheetEntry] = []
        for item in audiences {
            for entry in change(item.who, Self.own(item.audience, all))?.fresh ?? [] where seen.insert(entry.id).inserted { out.append(entry) }
        }
        return out.sorted { $0.page < $1.page }
    }

    /// Слова к новым листам: какие заменить и какие больше не нужны. Уже переведено.
    static func words(_ change: Change, name: String, object: String) -> String {
        let person = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines = [person.isEmpty ? ScreenText.tr("Здравствуйте!") : ScreenText.fill("%@, здравствуйте!", person)]
        if !change.fresh.isEmpty {
            let titles = change.fresh.map(\.title).joined(separator: "; ")
            lines.append(ScreenText.fill("По объекту «%@» поменялись чертежи. Новые листы: %@.", object, titles))
            if change.fresh.count > change.added { lines.append(ScreenText.tr("Прежние такие же листы больше не используйте.")) }
        }
        if !change.gone.isEmpty { lines.append(ScreenText.fill("Этих листов больше нет: %@.", change.gone.joined(separator: "; "))) }
        return lines.joined(separator: "\n")
    }

    /// Пометка на новом листе — вдоль левого поля, где чертежа нет: распечатки не перепутают.
    static func replacing(_ sheet: DSheet, since date: Date) -> DSheet {
        var next = sheet
        let day = Calendar(identifier: .gregorian).dateComponents([.day, .month, .year], from: date)
        let text = ScreenText.fill("Вместо листа от %@", String(format: "%02d.%02d.%d", day.day ?? 1, day.month ?? 1, day.year ?? 2000))
        next.items.append(DItem(.text(DText(position: DPoint(15, sheet.paper.height - 12), string: text, height: 4, angle: 90, h: .right)), .note))
        return next
    }

    // MARK: Хранение

    static func key(_ object: UUID?) -> String { "drawings.sent." + (object?.uuidString ?? "loose") }

    /// `target` — квартира целиком или комната: комплекты у них разные.
    static func load(_ object: UUID?, _ target: String, defaults: UserDefaults = .standard) -> DrawingHandout {
        book(object, defaults)[target] ?? DrawingHandout()
    }

    func save(_ object: UUID?, _ target: String, defaults: UserDefaults = .standard) {
        var all = Self.book(object, defaults)
        all[target] = self
        if let data = try? JSONEncoder().encode(all) { defaults.set(data, forKey: Self.key(object)) }
    }

    private static func book(_ object: UUID?, _ defaults: UserDefaults) -> [String: DrawingHandout] {
        guard let data = defaults.data(forKey: key(object)) else { return [:] }
        return (try? JSONDecoder().decode([String: DrawingHandout].self, from: data)) ?? [:]
    }
}
