import Foundation

// MARK: - Траты объекта: «дата · сумма · на что · кому · чек» внутри статей расходов
//
// Раньше у статьи были только две суммы (план и факт): «+» и голос просто прибавляли к факту, и на вопрос «на что ушли
// 480 тысяч» приложение не отвечало. Теперь каждая трата — запись в «Деньгах» объекта (`ObjectMoney.spends`).
// Главной суммой статьи остаётся `actual`: её читают виджет, Siri, выгрузка и соавторы на старой версии. Всё, что в
// `actual` не разложено по записям (внесено до появления списка или на старой версии), показывается строкой «Внесено
// раньше одной суммой» — старые деньги не теряются и не задваиваются.
// Здесь — счёт по списку, без изменений: строки статьи, деление по статьям, поиск той же покупки, статья для покупки,
// слияние двух участников. Правки — MoneyLedger.swift. Только Foundation: проверяется на Linux (Tests/Money).

/// Строка списка трат статьи.
struct SpendLine: Identifiable, Equatable {
    enum Origin: Equatable {
        /// Запись списка трат.
        case record
        /// Чек, записанный раньше: его сумма уже в статье, записи ещё нет.
        case oldReceipt
        /// Платёж по договору, отмеченный в прежней версии: сумма есть, даты нет.
        case oldPayment
        /// Внесено раньше одной суммой — без даты и «на что».
        case rest
    }

    let id: String
    let origin: Origin
    let record: SpendRecord
}

/// Окно «Изменить трату» открывается по строке (`navigationDestination(item:)`).
extension SpendLine: Hashable {
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Одна покупка целиком: запись или несколько записей с общим номером.
struct SpendPurchase: Identifiable, Equatable {
    let id: UUID
    let records: [SpendRecord]

    var total: Double { records.reduce(0) { $0 + $1.amount } }
    var date: Date? { records.compactMap(\.date).max() }
    var what: String { records.first { !$0.what.isEmpty }?.what ?? "" }
    var payee: String { records.first { !$0.payee.isEmpty }?.payee ?? "" }
    var receiptID: UUID? { records.compactMap(\.receiptID).first }
    var stageID: UUID? { records.compactMap(\.stageID).first }
}

/// Счёт по списку трат: строки статьи, остаток «одной суммой», деление по статьям, поиск той же покупки.
enum SpendBook {
    /// Мельче полрубля — округление, а не деньги.
    static let noise = 0.5
    /// Больше триллиона не бывает: лишние нули или чужой QR.
    static let limit = 1e12
    /// Статья оплаты по договору: «payment-<id этапа>» (`ProjectWorkspace.paymentBudgetID`).
    static let paymentPrefix = "payment-"
    /// У строки «внесено раньше» своей записи нет — номер постоянный, чтобы строка не менялась от показа к показу.
    static let restID = UUID(uuidString: "00000000-0000-4000-8000-0000000000BB")!

    static func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    /// Номер из слов: от одних и тех же слов на любом iPhone он один. Двое записали одно и то же — при слиянии запись одна.
    static func number(_ words: String...) -> UUID {
        let bytes = Array(words.joined(separator: "\u{1F}").utf8)
        // FNV‑1a по байтам вперёд и назад: `hashValue` у каждого запуска свой.
        func hash<S: Sequence>(_ list: S) -> UInt64 where S.Element == UInt8 { list.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x0100_0000_01B3 } }
        var out = [hash(bytes), hash(bytes.reversed())].flatMap { word in (0..<8).map { UInt8(truncatingIfNeeded: word >> UInt64(56 - $0 * 8)) } }
        out[6] = out[6] & 0x0F | 0x80
        out[8] = out[8] & 0x3F | 0x80
        return UUID(uuid: (out[0], out[1], out[2], out[3], out[4], out[5], out[6], out[7], out[8], out[9], out[10], out[11], out[12], out[13], out[14], out[15]))
    }

    /// Траты статьи, новые первыми: записи, чеки прежних версий и в конце — внесённое раньше одной суммой.
    static func lines(itemID: String, actual: Double, money: ObjectMoney) -> [SpendLine] {
        let spends = money.linkedSpends
        let linked = Set(spends.compactMap(\.receiptID))
        let old = money.receipts.filter { $0.budgetItemID == itemID && $0.listed != true && !linked.contains($0.id) }
        let isPayment = itemID.hasPrefix(paymentPrefix)
        var out = spends.filter { $0.itemID == itemID }.map { SpendLine(id: $0.id.uuidString, origin: .record, record: $0) }
        // Квитанция к платежу сумму не прибавляла: её показывает сама строка платежа.
        if !isPayment {
            out += old.map { SpendLine(id: $0.id.uuidString, origin: .oldReceipt, record: SpendRecord(oldReceipt: $0, itemID: itemID)) }
        }
        out.sort { newer($0.record, $1.record) }
        let left = rounded(actual - out.reduce(0) { $0 + $1.record.amount })
        if abs(left) >= noise {
            var rest = SpendRecord(id: restID, itemID: itemID, amount: left, date: nil, createdAt: .distantPast)
            if isPayment {
                rest.source = .payment
                rest.stageID = UUID(uuidString: String(itemID.dropFirst(paymentPrefix.count)))
                rest.receiptID = old.first?.id
                rest.date = old.first?.date
            }
            out.append(SpendLine(id: "rest-" + itemID, origin: isPayment ? .oldPayment : .rest, record: rest))
        }
        return out
    }

    /// Новые выше; без даты — в конце.
    static func newer(_ a: SpendRecord, _ b: SpendRecord) -> Bool {
        let x = a.date ?? .distantPast, y = b.date ?? .distantPast
        return x != y ? x > y : a.createdAt > b.createdAt
    }

    /// Разделить сумму по весам целыми рублями; копейки и остаток — последней доле. Все веса нулевые — поровну.
    static func split(_ total: Double, weights: [Double]) -> [Double] {
        guard !weights.isEmpty else { return [] }
        let clean = weights.map { $0.isFinite && $0 > 0 ? $0 : 0 }
        let sum = clean.reduce(0, +)
        let shares = sum > 0 ? clean.map { $0 / sum } : clean.map { _ in 1 / Double(clean.count) }
        var out = shares.map { share -> Double in
            let part = total * share
            // 6999,9999999 — это 7000: погрешность деления не отнимает рубль у доли.
            return (part + (part < 0 ? -1e-6 : 1e-6)).rounded(.towardZero)
        }
        guard let last = shares.lastIndex(where: { $0 > 0 }) else { return out }
        out[last] = rounded(total - out.enumerated().reduce(0) { $1.offset == last ? $0 : $0 + $1.element })
        return out
    }

    /// Покупки из записей, новые первыми.
    static func purchases(_ spends: [SpendRecord]) -> [SpendPurchase] {
        var order: [UUID] = []
        var groups: [UUID: [SpendRecord]] = [:]
        for spend in spends {
            if groups[spend.purchaseID] == nil { order.append(spend.purchaseID) }
            groups[spend.purchaseID, default: []].append(spend)
        }
        return order.map { SpendPurchase(id: $0, records: groups[$0] ?? []) }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    /// Какую покупку ищем, чтобы не записать её дважды.
    enum Twin {
        /// Сняли чек: ищем уже записанную без чека (из списка закупки, руками, платёж) — чек приложим к ней.
        case withoutReceipt
        /// «Оплатил» в закупке: ищем уже записанную по чеку — список только отметим записанным.
        case byReceipt
        /// Вписали руками или сказали голосом в тот же день, а теперь записывают ещё раз — из закупки или вторым разом.
        case byHand
    }

    /// Похоже, эту покупку уже записали: рядом по дню и по сумме. Из списка закупки сумма плановая — расходится сильнее;
    /// вписанная руками — почти точная.
    static func twin(_ kind: Twin, total: Double, date: Date, in spends: [SpendRecord], calendar: Calendar = .current) -> SpendPurchase? {
        guard total > 0 else { return nil }
        let candidates = purchases(spends).filter { purchase in
            guard purchase.total > 0, let day = purchase.date else { return false }
            let planned: Bool
            switch kind {
            case .withoutReceipt:
                guard purchase.records.allSatisfy({ $0.receiptID == nil }) else { return false }
                planned = purchase.records.contains { $0.source == .shopping }
            case .byReceipt:
                guard purchase.records.allSatisfy({ $0.receiptID != nil && $0.source == .receipt }) else { return false }
                planned = true
            case .byHand:
                guard purchase.records.allSatisfy({ $0.receiptID == nil && $0.stageID == nil && ($0.source == .manual || $0.source == .voice) }) else { return false }
                planned = false
            }
            let days = abs(calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: date)).day ?? 99)
            // Вписанное руками — только соседний день: одинаковые суммы на неделе бывают и у разных покупок.
            return days <= (kind == .byHand ? 1 : 3) && abs(purchase.total - total) <= max(20, total * (planned ? 0.35 : 0.03))
        }
        return candidates.min { abs($0.total - total) < abs($1.total - total) }
    }

    /// «Плиточный клей, затирка и ещё 3» — на что ушла покупка из списка.
    static func what(_ names: [String], limit: Int = 2, more: (Int) -> String) -> String {
        let clean = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let shown = clean.prefix(limit).joined(separator: ", ")
        return clean.count > limit ? shown + " " + more(clean.count - limit) : shown
    }
}

extension ObjectMoney {
    /// Записи, у которых чек — только если он есть в «Чеках»: чек могли убрать мимо правок денег (прежняя версия у соавтора),
    /// и «чек» у траты ничего бы не открыл. Чек вернут — связь на месте.
    var linkedSpends: [SpendRecord] {
        let known = Set(receipts.map(\.id))
        return spends.map { spend in
            guard let id = spend.receiptID, !known.contains(id) else { return spend }
            var out = spend
            out.receiptID = nil
            return out
        }
    }

    /// Подпись чека следует за его записями: статья самой крупной части и этап платежа. Записей нет — в «Потрачено» его нет.
    /// Статью по этой подписи покажет и прежняя версия.
    mutating func relink(_ id: UUID) {
        guard let at = receipts.firstIndex(where: { $0.id == id }) else { return }
        let parts = spends.filter { $0.receiptID == id }
        receipts[at].budgetItemID = parts.max { abs($0.amount) < abs($1.amount) }?.itemID
        receipts[at].listed = true
        if let stage = parts.compactMap(\.stageID).first { receipts[at].stageID = stage }
    }

    /// Похоже, этот чек уже сняли: без QR‑кода номера нет — сверяем сумму, день и магазин.
    func similarReceipt(total: Double, date: Date?, storeName: String, calendar: Calendar = .current) -> ReceiptRecord? {
        guard let date, total != 0 else { return nil }
        let shop = storeName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return receipts.first { receipt in
            guard abs(receipt.total - total) < 1, let day = receipt.date, calendar.isDate(day, inSameDayAs: date) else { return false }
            let other = receipt.storeName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return shop.isEmpty || other.isEmpty || shop == other
        }
    }
}

// MARK: - С чем сравниваем потраченное

/// Слова одни на всё приложение: «Бюджет» — сколько готовы потратить, «Смета» — сколько должно стоить, «Потрачено» —
/// сколько ушло. Полоса сравнивает траты с бюджетом хозяина, а пока он не назван — со сметой.
struct MoneyGauge: Equatable {
    var spent: Double
    /// «Мой бюджет»; 0 — не указан.
    var limit: Double
    /// Смета — сумма планов по статьям; 0 — не посчитана.
    var planned: Double
    /// Сколько по графику платежей должно быть заплачено к сегодняшнему дню; nil — графика с датами нет.
    var schedule: Double? = nil
    /// Сумма договора и сколько по нему уже заплачено.
    var contract: Double = 0
    var paid: Double = 0

    enum Verdict: Equatable {
        /// Ни бюджета, ни сметы: сравнивать не с чем.
        case unknown
        case over(Double)
        /// Смета дороже бюджета — ещё не потратили, но не хватит.
        case estimateOver(Double)
        case ahead
        case fits
    }

    static func cap(limit: Double, planned: Double) -> Double { limit > 0 ? limit : max(0, planned) }

    var cap: Double { Self.cap(limit: limit, planned: planned) }
    var capIsLimit: Bool { limit > 0 }
    var left: Double { cap - spent }
    /// Доля полосы 0…1.
    var share: Double { cap > 0 ? min(max(spent / cap, 0), 1) : 0 }

    /// График платежей — это договор. Договор почти на всю сумму — с графиком сравнимы все траты, иначе — только заплаченное
    /// по договору: 385 000 трат рядом со 180 000 «по графику» выглядели бы перерасходом.
    var scheduleCoversAll: Bool { cap <= 0 || contract >= cap * 0.75 }

    /// Где на полосе трат отметка «к сегодняшнему дню по графику», 0…1; nil — график не про все траты.
    var scheduleShare: Double? {
        guard let schedule, schedule > 0, cap > 0, scheduleCoversAll else { return nil }
        return min(schedule / cap, 1)
    }

    /// Тратим быстрее графика. График — это платежи по договору: если материалы в него не входят, сравниваем с графиком
    /// только заплаченное по договору, иначе купленная плитка выглядела бы нарушением графика.
    var isAhead: Bool {
        guard let schedule, schedule > 0 else { return false }
        return (scheduleCoversAll ? spent : paid) > schedule * 1.05
    }

    var verdict: Verdict {
        guard cap > 0 else { return .unknown }
        if spent > cap + SpendBook.noise { return .over(spent - cap) }
        if limit > 0, planned > limit + SpendBook.noise { return .estimateOver(planned - limit) }
        return isAhead ? .ahead : .fits
    }
}

// MARK: - В какую статью записать покупку

/// Статья расходов для покупки — из статей этого объекта: у квартиры электрика идёт в «Электрику», у дома — в «Инженерию».
/// Раньше покупка по электрике в квартире заводила новую «Инженерию», а в «Электрике» так и стояло «0 из …».
enum PurchaseArticle {
    /// Не поняли, на что потратили: честная статья вместо первой попавшейся («Демонтаж»).
    static let other = "Прочие расходы"

    private enum Keys {
        static let delivery = ["доставк", "вывоз", "грузчик", "экскаватор", "манипулятор", "автокран", "разгрузк", "самосвал"]
        static let demolition = ["демонтаж", "снос", "слом"]
        static let ventilation = ["вентиляц", "вентилятор", "кондиционер", "сплит", "воздуховод", "вытяжк", "вытяжн"]
        static let furniture = ["мебел", "диван", "кроват", "шкаф", "=стол", "столешниц", "=стул", "стулья", "кухн", "холодильник", "духов",
                                "стиральн", "посудомо", "телевизор", "матрас"]
        static let windows = ["=окно", "=окна", "оконн", "стеклопакет", "подоконн", "=отлив", "отливы", "москит", "откос"]
        static let doors = ["двер", "межкомнатн", "наличник"]
        /// Мастера: «отдал 5000 сантехнику», «кровельщику».
        static let plumber = ["сантех"]
        static let roofer = ["кровел", "крыш"]
    }

    /// Названия статей по смыслу покупки, по порядку предпочтения: квартира, помещение, дом. nil — по словам не понять.
    static func candidates(for name: String, stage known: ShoppingStage? = nil) -> [String]? {
        func has(_ keys: [String]) -> Bool { ShoppingClassifier.matches(name, keys) }
        if has(Keys.delivery) { return ["Доставка и вывоз мусора", "Доставка и техника"] }
        if has(Keys.demolition) { return ["Демонтаж", "Подготовка", "Черновые работы"] }
        if has(Keys.ventilation) { return ["Вентиляция и кондиционирование", "Мебель и техника", "Инженерия"] }
        let stage: ShoppingStage
        if let known {
            stage = known
        } else {
            typealias K = ShoppingClassifier.Keys
            let known = [K.electrical, K.plumbing, K.tools, K.finish, K.rough, K.walls, K.foundation, K.roof, K.facade]
            let own = [Keys.furniture, Keys.windows, Keys.doors, Keys.plumber, Keys.roofer]
            guard known.contains(where: has) || own.contains(where: has) else { return nil }
            stage = has(Keys.plumber) ? .plumbing : ShoppingClassifier.stage(for: name)
        }
        if stage == .electrical { return ["Электрика", "Электрика и слаботочка", "Инженерия"] }
        if stage == .plumbing { return ["Сантехника", "Инженерия"] }
        if has(Keys.windows) {
            return has(ShoppingClassifier.Keys.walls) ? ["Двери и окна", "Коробка", "Отделка"] : ["Двери и окна", "Отделка"]
        }
        if has(Keys.doors) { return ["Двери и окна", "Отделка"] }
        if has(ShoppingClassifier.Keys.walls) { return ["Коробка", "Черновые работы"] }
        if has(ShoppingClassifier.Keys.foundation) { return ["Фундамент", "Черновые работы"] }
        if has(ShoppingClassifier.Keys.roof + Keys.roofer) { return ["Кровля", "Черновые работы"] }
        if has(ShoppingClassifier.Keys.facade) { return ["Фасад", "Отделка"] }
        if has(Keys.furniture) { return ["Мебель и техника", "Вывеска и оборудование", "Отделка"] }
        if stage == .rough { return ["Черновые работы", "Отделка"] }
        return ["Отделка", "Черновые работы"]
    }

    /// Название статьи для покупки или фразы. `titles` — статьи объекта, `spare` — выключенные из расчёта (берём, только
    /// если среди обычных подходящей нет). Подходящей нет вовсе — первая по смыслу, её заведут; nil — по словам не понять.
    static func title(for name: String, stage: ShoppingStage? = nil, in titles: [String], spare: [String] = []) -> String? {
        if let own = ownTitle(for: name, in: titles) { return own }
        guard let wanted = candidates(for: name, stage: stage) else { return nil }
        return pick(wanted, titles: titles, spare: spare) ?? wanted[0]
    }

    /// Статью назвали словом из другого типа объекта («Коробка», «Доставка и техника» от голоса, а объект — квартира):
    /// ближайшая по смыслу статья этого объекта. Похожей нет — как назвали.
    static func resolve(_ title: String, in titles: [String], spare: [String] = []) -> String {
        pick([title] + (alike[title] ?? []), titles: titles, spare: spare) ?? title
    }

    private static func pick(_ wanted: [String], titles: [String], spare: [String]) -> String? {
        for list in [titles, spare] {
            let known = Dictionary(list.map { (ShoppingClassifier.normalized($0), $0) }, uniquingKeysWith: { first, _ in first })
            for title in wanted { if let found = known[ShoppingClassifier.normalized(title)] { return found } }
        }
        return nil
    }

    private static let alike: [String: [String]] = [
        "Подготовка": ["Демонтаж"], "Демонтаж": ["Подготовка", "Черновые работы"],
        "Фундамент": ["Черновые работы"], "Коробка": ["Черновые работы"], "Кровля": ["Черновые работы"], "Черновые работы": ["Отделка"],
        "Фасад": ["Отделка"], "Двери и окна": ["Отделка"],
        "Электрика": ["Электрика и слаботочка", "Инженерия"], "Электрика и слаботочка": ["Электрика", "Инженерия"], "Сантехника": ["Инженерия"],
        "Вентиляция и кондиционирование": ["Инженерия", "Мебель и техника"],
        "Мебель и техника": ["Вывеска и оборудование", "Отделка"], "Вывеска и оборудование": ["Мебель и техника"],
        "Доставка и техника": ["Доставка и вывоз мусора"], "Доставка и вывоз мусора": ["Доставка и техника"]
    ]

    /// Готовые статьи всех типов объекта (`ProjectKind.budgetTitles`): для них работают `candidates`, а не совпадение слов —
    /// «коробка распаечная» не «Коробка» дома. Их названия переводятся, свои — показываются как есть.
    static let builtIn: Set<String> = [
        "Подготовка", "Фундамент", "Коробка", "Кровля", "Инженерия", "Фасад", "Отделка", "Доставка и техника", "Демонтаж", "Черновые работы",
        "Электрика", "Сантехника", "Двери и окна", "Мебель и техника", "Доставка и вывоз мусора", "Электрика и слаботочка",
        "Вентиляция и кондиционирование", "Вывеска и оборудование", other
    ]

    /// Своя статья названа словом из покупки: «Кухня» — «фасады для кухни», «Плитка» — «плитка в ванную». Слова короче
    /// четырёх букв и общие («работы», «материалы») не считаем.
    private static func ownTitle(for name: String, in titles: [String]) -> String? {
        let common: Set<String> = ["работы", "работа", "материалы", "оплата", "договору", "смета", "смете", "прочее", "подрядчик", "ремонт"]
        let words = ShoppingClassifier.normalized(name).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return titles.first { title in
            guard !builtIn.contains(title) else { return false }
            return stems(title).filter { !common.contains($0.word) }.contains { stem in words.contains { $0.hasPrefix(stem.stem) } }
        }
    }

    /// Основы слов названия: «Черновые работы» → «чернов», «работ».
    private static func stems(_ title: String) -> [(word: String, stem: String)] {
        ShoppingClassifier.normalized(title).split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 4 }
            .map { ($0, String($0.prefix(max(4, $0.count - ($0.count > 6 ? 2 : 1))))) }
    }

    /// За какие статьи этап оплаты — по словам договора: «после демонтажа, черновой электрики и сантехники» → «Демонтаж»,
    /// «Черновые работы», «Электрика», «Сантехника». Только подсказка: человек подтверждает или меняет. Пусто — не понять.
    static func titles(forStage text: String, in titles: [String]) -> [String] {
        let words = ShoppingClassifier.normalized(text).split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 4 }
        let common: Set<String> = ["работы", "работ", "материалы", "оплата", "договору"]
        var found = Set<String>()
        for title in titles where stems(title).contains(where: { stem in
            !common.contains(stem.word) && words.contains { $0.hasPrefix(stem.stem) }
        }) { found.insert(title) }
        for word in words where !common.contains(word) {
            if let wanted = candidates(for: word), let title = pick(wanted, titles: titles, spare: []) { found.insert(title) }
        }
        return titles.filter { found.contains($0) }
    }
}

// MARK: - Покупка из списка закупки

/// Купленное в «Закупке», которого ещё нет в «Потрачено»: по статьям объекта, с плановой суммой. Дальше три пути — снять
/// чек (точная сумма), записать по плану или не записывать; список в любом случае отмечает эти товары записанными.
struct PurchaseDraft: Identifiable, Equatable {
    struct Part: Equatable {
        /// Название статьи этого объекта.
        var article: String
        var amount: Double
        var names: [String]
    }

    /// Номер покупки в «Потрачено» (`SpendRecord.purchaseID`). Собран из товаров списка и дня покупки: у двоих, открывших один
    /// список, он один — вторая «Записать» ту же покупку не удвоит.
    var id = UUID()
    var parts: [Part]
    /// Товары списка, которые войдут в покупку.
    var itemIDs: [UUID]
    /// У скольких товаров нет цены: в сумму они не вошли, точную даст чек.
    var unpriced = 0
    /// Магазин, если все товары из одного.
    var shop = ""

    /// Сумма по ценам списка, целыми рублями.
    var total: Double { parts.reduce(0) { $0 + $1.amount } }
    var names: [String] { parts.flatMap(\.names) }
}

extension ShoppingList {
    /// Купленное, но не записанное: `ids` — только эти товары («Оплатил»), nil — всё пропущенное. `article` подбирает статью
    /// объекта (`MoneyLedger.article(for:stage:)`). nil — записывать нечего; пропущенное без единой цены тоже не предлагаем:
    /// сразу после «Оплатил» его сумму ещё даст чек, а карточка «Куплено, но не записано · 0 ₽» висела бы вечно.
    func purchase(_ ids: [UUID]? = nil, article: (ShoppingItem) -> String) -> PurchaseDraft? {
        var draft = PurchaseDraft(parts: [], itemIDs: [])
        var shops = Set<String>(), marks: [String] = []
        for item in items where item.unrecordedCount > 1e-9 && (ids?.contains(item.id) ?? true) {
            let amount = item.unrecordedSpend.rounded()
            let title = article(item)
            draft.itemIDs.append(item.id)
            marks.append(String(format: "%@ %.0f %.3f %.3f", item.key, item.boughtAt?.timeIntervalSinceReferenceDate ?? 0, item.unrecordedCount, item.boughtCount))
            if amount < 1 { draft.unpriced += 1 }
            shops.insert((item.storeName ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            if let index = draft.parts.firstIndex(where: { $0.article == title }) {
                draft.parts[index].amount += amount
                draft.parts[index].names.append(item.name)
            } else {
                draft.parts.append(PurchaseDraft.Part(article: title, amount: amount, names: [item.name]))
            }
        }
        if shops.count == 1 { draft.shop = shops.first ?? "" }
        draft.id = SpendBook.number("purchase", marks.sorted().joined(separator: "\n"))
        return draft.itemIDs.isEmpty || (ids == nil && draft.total < 1) ? nil : draft
    }

    /// Что из чека есть в списке и ещё не куплено: «Отметить купленным: 3» — и строки чека, которые к товару подошли.
    /// `unrecorded` — и купленное, которого нет в «Потрачено»: отметили кружком раньше, чем сняли чек.
    func matches(_ lines: [ReceiptItem], unrecorded: Bool = true) -> [(id: UUID, lines: [ReceiptItem])] {
        let paid = lines.filter { $0.sum > 0 }
        var out: [(id: UUID, lines: [ReceiptItem])] = []
        for (line, id) in matches(paid.map(\.name), among: { !$0.isBought || unrecorded && $0.unrecordedCount > 1e-9 }) {
            if let at = out.firstIndex(where: { $0.id == id }) { out[at].lines.append(paid[line]) } else { out.append((id, [paid[line]])) }
        }
        return out
    }

    /// Отметить их купленными; по чеку взяли меньше, чем нужно, — остальное «докупить». Купленное раньше чека остаётся как есть.
    /// Цена — такая, чтобы «куплено на …» сошлось с чеком: там может быть другая упаковка. Часть товара уже записана другой
    /// покупкой — цену не трогаем.
    @discardableResult
    mutating func markBought(by lines: [ReceiptItem], unrecorded: Bool = true, now: Date = Date()) -> [UUID] {
        let found = matches(lines, unrecorded: unrecorded)
        for (id, lines) in found {
            guard let at = items.firstIndex(where: { $0.id == id }) else { continue }
            if !items[at].isBought {
                if let got = items[at].count(in: lines), got < items[at].remainingCount(reserve: reserve) - 1e-6 {
                    items[at].status = .needed
                    items[at].takenBy = nil
                    items[at].boughtCount += got
                    items[at].boughtAt = now
                } else {
                    setStatus(.bought, of: id, now: now)
                }
            }
            guard items[at].allRecorded.isEmpty, items[at].boughtCount > 0 else { continue }
            items[at].actualPrice = SpendBook.rounded(lines.reduce(0) { $0 + $1.sum } / items[at].boughtCount)
        }
        updatedAt = now
        return found.map(\.id)
    }

    /// Какими покупками уже записаны товары этих строк чека.
    func purchases(in lines: [ReceiptItem]) -> [UUID] {
        matches(lines.map(\.name), among: { $0.purchaseID != nil }).compactMap { item($0.id)?.purchaseID }
    }
}

extension ShoppingItem {
    /// Сколько единиц покупки в строках чека: «2 × 500» у мешков — два мешка, 60 кг — тоже два по 30. nil — не понять: количества нет
    /// или продали другой фасовкой (саморезы пачкой, а в списке они штуками).
    func count(in lines: [ReceiptItem]) -> Double? {
        let isPacked = package != nil || fixedPacks != nil
        var total = 0.0, isSure = true
        for line in lines {
            guard let count = line.count, count > 0, isPacked || line.name.lowercased().range(of: #"\d\s*шт"#, options: .regularExpression) == nil else { return nil }
            let own = ShoppingUnits.normalize(line.unit)
            if let package, package.size > 0, package.unit != "шт", own == package.unit || own.isEmpty && count != count.rounded() {
                total += count / package.size
            } else if own.isEmpty || own == unit && !isPacked || ShoppingUnits.isCountable(own) && (isPacked || ShoppingUnits.isCountable(unit)) {
                total += count
                if own.isEmpty, !isPacked, !ShoppingUnits.isCountable(unit) { isSure = false }
            } else {
                return nil
            }
        }
        let each = lines.reduce(0) { $0 + $1.sum } / total
        guard let price = effectivePrice, price > 0 else { return isSure ? total : nil }
        return each > price * 3 || each < price / 3 ? nil : total
    }
}


// MARK: - Совместный доступ: слияние трат и сумм статей

/// Двое записали траты одновременно: раньше у статьи побеждала более поздняя сумма и чужая трата пропадала. Теперь списки
/// складываются по записям, а сумма статьи считается заново: внесённое раньше одной суммой плюс все траты.
/// Одно и то же дело, сделанное обоими сразу, остаётся одним: оплата этапа, покупка из списка закупки, один бумажный чек.
struct SpendMerge {
    struct Side {
        var items: [ProjectBudgetItem]
        var money: ObjectMoney
        /// «Когда меняли» и «надгробия» участника (`ProjectWorkspace.stamps`, `deletedIDs`).
        var stamps: [String: Date]
        var deleted: [String: Date]

        func item(_ id: String) -> ProjectBudgetItem? { items.first { $0.id == id } }

        /// Когда участник менял или удалял эту запись; nil — он о ней не знает.
        func time(_ key: String) -> Date? { [stamps[key], deleted[key]].compactMap { $0 }.max() }

        /// Участник видел эту трату и не удалял: отметка у него есть, даже если самого списка его версия не хранит.
        func knows(_ spend: SpendRecord) -> Bool {
            let key = SpendMerge.key(spend)
            guard let seen = stamps[key] else { return false }
            return deleted[key].map { seen > $0 } ?? true
        }
    }

    /// Что вышло: статьи с верными суммами, «Деньги» и отметки — у выбранного из двух одинаковых дел они свои.
    struct Settled {
        var items: [ProjectBudgetItem]
        var money = ObjectMoney()
        var stamps: [String: Date]
        var deleted: [String: Date]

        fileprivate mutating func bury(_ spend: SpendRecord, _ now: Date) {
            stamps[SpendMerge.key(spend)] = nil
            deleted[SpendMerge.key(spend)] = now
        }
        fileprivate mutating func touch(_ key: String, _ now: Date) {
            stamps[key] = now
            deleted[key] = nil
        }
    }

    /// Ключи отметок. У статьи их три: `itemKey` — менялась вообще, `articleKey` — название, план или «в расчёте»,
    /// `baseKey` — внесённое раньше одной суммой. Без двух последних трата одного затирала бы план, вписанный другим.
    static let spendKey = "spend:", receiptKey = "receipt:", itemKey = "budget:", articleKey = "article:", baseKey = "base:"
    static let bookKey = "moneyBook"
    static func key(_ spend: SpendRecord) -> String { spendKey + spend.id.uuidString }

    var local: Side
    var remote: Side
    /// Общие отметки и надгробия: у каждого ключа — более поздние.
    var stamps: [String: Date]
    var deleted: [String: Date]

    /// Сумма статьи без её трат: внесённое раньше одной суммой и чеки прежних версий. Трата, выделенная из этой суммы,
    /// её не уменьшает (`carried`): двое разбирают её сразу, и никто не затирает другого.
    static func base(_ item: ProjectBudgetItem, spends: [SpendRecord]) -> Double {
        SpendBook.rounded(item.actual - spends.reduce(0) { $1.itemID == item.id ? $0 + $1.amount - $1.carried : $0 })
    }

    /// Отметки после правки: что изменилось в статьях, тратах и чеках (зовёт `ProjectWorkspace.recordChanges`).
    static func record(from old: MoneyLedger, to new: MoneyLedger, touch: (String) -> Void, bury: (String) -> Void) {
        guard old != new else { return }
        func list<T: Identifiable & Equatable>(_ prefix: String, _ before: [T], _ after: [T], _ key: (T) -> String) {
            guard before != after else { return }
            let was = Dictionary(before.map { (key($0), $0) }, uniquingKeysWith: { _, last in last })
            var seen = Set<String>()
            for item in after {
                let k = key(item)
                seen.insert(k)
                if was[k] != item { touch(prefix + k) }
            }
            for k in was.keys where !seen.contains(k) { bury(prefix + k) }
        }
        list(itemKey, old.items, new.items) { $0.id }
        list(spendKey, old.money.spends, new.money.spends) { $0.id.uuidString }
        list(receiptKey, old.money.receipts, new.money.receipts) { $0.id.uuidString }
        for item in new.items {
            guard let was = old.item(item.id) else { continue }
            if was.title != item.title || was.planned != item.planned || was.included != item.included || was.shares != item.shares { touch(articleKey + item.id) }
            if abs(base(was, spends: old.money.spends) - base(item, spends: new.money.spends)) >= 0.01 { touch(baseKey + item.id) }
        }
        if old.money != new.money { touch(bookKey) }
    }

    private func alive(_ key: String) -> Bool {
        guard let buried = deleted[key] else { return true }
        return (stamps[key] ?? .distantPast) > buried
    }

    /// Чья правка позже; nil — отметок нет или они одинаковые.
    private func localIsNewer(_ key: String) -> Bool? {
        let l = local.stamps[key], r = remote.stamps[key]
        return l == r ? nil : (l ?? .distantPast) > (r ?? .distantPast)
    }

    // MARK: Траты

    /// Объединённый список: у каждой записи — более поздняя правка, удалённое не возвращается.
    func spends() -> [SpendRecord] {
        var mine: [UUID: SpendRecord] = [:]
        for spend in local.money.spends { mine[spend.id] = spend }
        var seen = Set<UUID>()
        var out: [SpendRecord] = []
        for spend in remote.money.spends where seen.insert(spend.id).inserted && alive(Self.key(spend)) {
            out.append(mine[spend.id].map { joined($0, spend) } ?? spend)
        }
        for spend in local.money.spends where seen.insert(spend.id).inserted && alive(Self.key(spend)) { out.append(spend) }
        return out
    }

    /// Одна запись с двух iPhone — более поздняя.
    private func joined(_ mine: SpendRecord, _ theirs: SpendRecord) -> SpendRecord {
        localIsNewer(Self.key(theirs)) == true ? keepReceipt(mine, from: theirs, side: local) : keepReceipt(theirs, from: mine, side: remote)
    }

    /// Позже правил тот, кто о приложенном чеке ещё не знал (`side`): чек и точная сумма остаются, иначе чек стал бы «не записан».
    private func keepReceipt(_ last: SpendRecord, from earlier: SpendRecord, side: Side) -> SpendRecord {
        guard last.receiptID == nil, let id = earlier.receiptID, side.time(Self.receiptKey + id.uuidString) == nil,
              !side.money.receipts.contains(where: { $0.id == id }), alive(Self.receiptKey + id.uuidString) else { return last }
        var out = last
        out.receiptID = id
        if out.payee.isEmpty { out.payee = earlier.payee }
        // Сумму платежа называет договор, а не квитанция.
        guard out.stageID == nil else { return out }
        out.amount = earlier.amount
        out.date = earlier.date
        out.source = earlier.source
        return out
    }

    /// Оба сделали одно и то же, не зная друг о друге. У кого позже — того и записи; остальные уходят, а не прибавляются.
    private func pickSide(_ mine: [SpendRecord], _ theirs: [SpendRecord], _ l: Date, _ r: Date) -> Bool {
        if l != r { return l > r }
        let a = mine.reduce(0) { $0 + $1.amount }, b = theirs.reduce(0) { $0 + $1.amount }
        return a != b ? a > b : (mine.map(\.id.uuidString).min() ?? "") > (theirs.map(\.id.uuidString).min() ?? "")
    }

    /// Платёж по договору меняли оба: отметили оплату, доплатили удержанное, сняли отметку, выбрали статьи. Это одна оплата —
    /// побеждает более поздняя правка целиком, иначе в «Потрачено» было бы два платежа вместо одного.
    private func settlePayments(_ list: [SpendRecord], _ out: inout Settled, _ now: Date) -> [SpendRecord] {
        var list = list
        for stage in Set((local.money.spends + remote.money.spends).compactMap(\.stageID)) {
            let mine = local.money.spends.filter { $0.stageID == stage }, theirs = remote.money.spends.filter { $0.stageID == stage }
            var l: Date?, r: Date?
            for key in Set((mine + theirs).map(Self.key)) {
                let a = local.time(key), b = remote.time(key)
                if let a, a > b ?? .distantPast { l = max(l ?? a, a) }
                if let b, b > a ?? .distantPast { r = max(r ?? b, b) }
            }
            guard let l, let r else { continue }
            let isMine = pickSide(mine, theirs, l, r)
            let kept = isMine ? mine : theirs, other = isMine ? theirs : mine, ids = Set(kept.map(\.id))
            for spend in other where !ids.contains(spend.id) { out.bury(spend, now) }
            for spend in kept where !alive(Self.key(spend)) { out.touch(Self.key(spend), now) }
            list.removeAll { $0.stageID == stage }
            list += kept.map { spend in other.first { $0.id == spend.id }.map { keepReceipt(spend, from: $0, side: isMine ? local : remote) } ?? spend }
        }
        return list
    }

    /// Ту же покупку из закупки записали оба, не зная друг о друге, и разложили по‑разному: остаётся более поздняя.
    private func dropTwins(_ list: [SpendRecord], _ out: inout Settled, _ now: Date) -> [SpendRecord] {
        var pairs: [UUID: (mine: [SpendRecord], theirs: [SpendRecord])] = [:]
        for spend in list {
            guard let number = spend.groupID else { continue }
            if isNew(spend, to: remote) { pairs[number, default: ([], [])].mine.append(spend) }
            if isNew(spend, to: local) { pairs[number, default: ([], [])].theirs.append(spend) }
        }
        return without(pairs.values.flatMap { loser($0.mine, $0.theirs) }, list, &out, now)
    }

    /// Один бумажный чек — одна покупка. Приложили его к уже записанной (или к платежу), а второй в это время записал его
    /// отдельно — отдельная запись уходит; отдельно записали оба — остаётся более поздняя.
    private func dropSameReceipt(_ list: [SpendRecord], _ out: inout Settled, _ now: Date) -> [SpendRecord] {
        var byReceipt: [UUID: [SpendRecord]] = [:]
        for spend in list { if let id = spend.receiptID { byReceipt[id, default: []].append(spend) } }
        var gone: [SpendRecord] = []
        for parts in byReceipt.values where Set(parts.map(\.purchaseID)).count > 1 {
            let mine = parts.filter { $0.stageID == nil && isNew($0, to: remote) }, theirs = parts.filter { $0.stageID == nil && isNew($0, to: local) }
            gone += mine.count + theirs.count < parts.count ? mine + theirs : loser(mine, theirs)
        }
        return without(gone, list, &out, now)
    }

    /// Запись одного участника, о которой второй ещё не знает.
    private func isNew(_ spend: SpendRecord, to side: Side) -> Bool {
        side.time(Self.key(spend)) == nil && !side.money.spends.contains { $0.id == spend.id }
    }

    private func loser(_ mine: [SpendRecord], _ theirs: [SpendRecord]) -> [SpendRecord] {
        guard !mine.isEmpty, !theirs.isEmpty else { return [] }
        func last(_ side: Side, _ list: [SpendRecord]) -> Date { list.map { side.stamps[Self.key($0)] ?? $0.createdAt }.max() ?? .distantPast }
        return pickSide(mine, theirs, last(local, mine), last(remote, theirs)) ? theirs : mine
    }

    private func without(_ gone: [SpendRecord], _ list: [SpendRecord], _ out: inout Settled, _ now: Date) -> [SpendRecord] {
        for spend in gone { out.bury(spend, now) }
        let ids = Set(gone.map(\.id))
        return ids.isEmpty ? list : list.filter { !ids.contains($0.id) }
    }

    // MARK: Статьи

    /// Траты, которые уже сидят в суммах статей участника. Соавтор на старой версии списка не хранит, но отметку траты видел —
    /// значит, сумма статьи у него уже с ней.
    private func counted(_ side: Side, other: Side) -> [SpendRecord] {
        let own = Set(side.money.spends.map(\.id))
        return side.money.spends + other.money.spends.filter { !own.contains($0.id) && side.knows($0) }
    }

    /// Внесённое раньше одной суммой: у обоих одно и то же, пока его не поправили, — тогда более поздняя правка.
    private func base(_ itemID: String, _ mine: [SpendRecord], _ theirs: [SpendRecord]) -> Double {
        switch (local.item(itemID).map { Self.base($0, spends: mine) }, remote.item(itemID).map { Self.base($0, spends: theirs) }) {
        case let (l?, r?):
            guard let mine = localIsNewer(Self.baseKey + itemID) ?? localIsNewer(Self.itemKey + itemID) else { return max(l, r) }
            return mine ? l : r
        case let (l?, nil): return l
        case let (nil, r?): return r
        default: return 0
        }
    }

    /// Название, план и «в расчёте» — более поздние (`last`); план, сложенный из долей, — по долям: один перенёс кухню, другой
    /// ванную — остаются обе. Прежняя версия долей не хранит: план не поменялся — доли на месте.
    private func article(_ l: ProjectBudgetItem, _ r: ProjectBudgetItem, _ last: ProjectBudgetItem) -> ProjectBudgetItem {
        var out = last
        if l.shares != nil, r.shares != nil {
            out.shares = BudgetPlan.merged(l.planShares, r.planShares)
            out.planned = BudgetPlan.total(out.shares ?? [])
        } else if out.shares == nil {
            out.shares = [l, r].first { $0.shares != nil && $0.planned == out.planned }?.shares
        }
        return out
    }

    /// Статьи после слияния списков (`items`) — с верными суммами, и «Деньги». Статья, которую один удалил, а другой в это
    /// время записал в неё трату, возвращается с этой тратой: деньги не пропадают.
    func settled(_ items: [ProjectBudgetItem], now: Date = Date()) -> Settled {
        var out = Settled(items: items, stamps: stamps, deleted: deleted)
        var spends = settlePayments(self.spends(), &out, now)
        spends = dropTwins(spends, &out, now)
        spends = dropSameReceipt(spends, &out, now)
        var revived = Set<String>()
        for id in spends.map(\.itemID) where !out.items.contains(where: { $0.id == id }) {
            // Кто удалил статью, зная о трате в ней, — удалил и её (старая версия надгробий тратам не ставит).
            let gone = spends.filter { spend in
                spend.itemID == id && [local, remote].contains { side in
                    side.item(id) == nil && side.deleted[Self.itemKey + id] != nil && side.knows(spend)
                        && !side.money.spends.contains { $0.id == spend.id && $0.itemID != id }
                }
            }
            spends = without(gone, spends, &out, now)
            guard spends.contains(where: { $0.itemID == id }) else { continue }
            out.items.append(remote.item(id) ?? local.item(id) ?? ProjectBudgetItem(id: id, title: PurchaseArticle.other))
            out.touch(Self.itemKey + id, now)
            revived.insert(id)
            // Внесённое раньше ушло вместе со статьёй — брать из него больше нечего.
            for at in spends.indices where spends[at].itemID == id { spends[at].carried = 0 }
        }
        let mineCounted = counted(local, other: remote), theirsCounted = counted(remote, other: local)
        for index in out.items.indices {
            let id = out.items[index].id
            if let l = local.item(id), let r = remote.item(id) {
                out.items[index] = article(l, r, localIsNewer(Self.articleKey + id).map { $0 ? l : r } ?? out.items[index])
            } else if id.hasPrefix(BudgetPlan.itemPrefix), let gone = [local, remote].compactMap({ $0.item(id) == nil ? $0.deleted[Self.itemKey + id] : nil }).max() {
                out.items[index].dropShares(before: gone)
            }
            let listed = spends.reduce(0) { $1.itemID == id ? $0 + $1.amount - $1.carried : $0 }
            out.items[index].actual = max(0, SpendBook.rounded((revived.contains(id) ? 0 : base(id, mineCounted, theirsCounted)) + listed))
        }
        settleOldPayments(&spends, &out, now)
        out.money = ObjectMoney(receipts: receipts(), spends: spends)
        let linked = Set(spends.compactMap(\.receiptID))
        for receipt in out.money.receipts where receipt.listed == true || linked.contains(receipt.id) { out.money.relink(receipt.id) }
        return out
    }

    /// Соавтор на старой версии не видит оплату, разложенную по статьям, и отмечает платёж ещё раз — это те же деньги.
    /// Отметил больше (доплатил удержанное) — прибавляется только разница.
    private func settleOldPayments(_ spends: inout [SpendRecord], _ out: inout Settled, _ now: Date) {
        for index in out.items.indices.reversed() {
            let id = out.items[index].id
            guard id.hasPrefix(SpendBook.paymentPrefix), let stage = UUID(uuidString: String(id.dropFirst(SpendBook.paymentPrefix.count))) else { continue }
            let records = spends.filter { $0.stageID == stage }
            if !records.isEmpty {
                let paid = SpendBook.rounded(records.reduce(0) { $0 + $1.amount })
                let known = records.compactMap { spend in [local, remote].compactMap { $0.time(Self.key(spend)) }.max() }.max() ?? .distantPast
                let own = spends.reduce(0) { $1.itemID == id ? $0 + $1.amount : $0 }
                let more = [local, remote].map { side -> Double in
                    guard let item = side.item(id), !side.money.spends.contains(where: { $0.stageID == stage }),
                          (side.stamps[Self.itemKey + id] ?? .distantPast) > known else { return 0 }
                    return SpendBook.rounded(item.actual - paid)
                }.max() ?? 0
                if more >= 1 {
                    let rest = SpendRecord(id: SpendBook.number("old payment", id, "\(paid)", "\(more)"), itemID: id, amount: more, date: nil,
                                           what: out.items[index].title, stageID: stage, source: .payment, createdAt: now)
                    spends.append(rest)
                    out.touch(Self.key(rest), now)
                }
                out.items[index].actual = SpendBook.rounded(own + (more >= 1 ? more : 0))
            }
            // Своей статьи платежу больше не нужно: деньги — в статьях, которые выбрал человек.
            if out.items[index].actual < SpendBook.noise, out.items[index].planned == 0, !spends.contains(where: { $0.itemID == id }) { out.items.remove(at: index) }
        }
    }

    // MARK: Чеки

    /// Чеки двух участников. У каждого чека своя отметка; у записанных на старой версии её нет — для них, как раньше, решает
    /// более поздняя правка всего списка (`bookKey`): удалённый там чек не возвращается.
    func receipts() -> [ReceiptRecord] {
        let bookLocal = local.stamps[Self.bookKey] ?? .distantPast, bookRemote = remote.stamps[Self.bookKey] ?? .distantPast
        func stamp(_ side: Side, _ id: UUID) -> Date? { side.stamps[Self.receiptKey + id.uuidString] }
        func keep(_ id: UUID, winner: Bool) -> Bool {
            let last = [stamp(local, id), stamp(remote, id)].compactMap { $0 }.max()
            if let buried = deleted[Self.receiptKey + id.uuidString] { return (last ?? .distantPast) > buried }
            return last != nil || winner
        }
        var mine: [UUID: ReceiptRecord] = [:]
        for receipt in local.money.receipts { mine[receipt.id] = receipt }
        var seen = Set<UUID>()
        var out: [ReceiptRecord] = []
        for receipt in remote.money.receipts where seen.insert(receipt.id).inserted {
            guard keep(receipt.id, winner: mine[receipt.id] != nil || bookRemote >= bookLocal) else { continue }
            guard let own = mine[receipt.id] else { out.append(receipt); continue }
            let l = stamp(local, receipt.id) ?? bookLocal, r = stamp(remote, receipt.id) ?? bookRemote
            // Никто не правил — свой: прежняя версия у соавтора возвращает чек без покупок и подписи.
            var last = l >= r ? own : receipt
            // Сумма уже в списке трат — это не отменяется; фото у каждого iPhone своё.
            if own.listed == true || receipt.listed == true { last.listed = true }
            if last.items.isEmpty { last.items = own.items.isEmpty ? receipt.items : own.items }
            // Своей отметки у чека соавтора нет — его версия прежняя: ни платежа, ни «что купили» она не знает.
            if stamp(remote, receipt.id) == nil {
                last.stageID = last.stageID ?? own.stageID
                if last.what.isEmpty { last.what = own.what }
            }
            last.photoID = own.photoID ?? last.photoID
            out.append(last)
        }
        for receipt in local.money.receipts where seen.insert(receipt.id).inserted {
            if keep(receipt.id, winner: bookLocal >= bookRemote) { out.append(receipt) }
        }
        return out
    }
}
