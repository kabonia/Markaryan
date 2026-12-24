import Foundation

// MARK: - Поиск по своему: люди, дела, бумаги, деньги, покупки — во всех объектах сразу
// В поле поиска написано «Плитка, Олег, договор, рулетка», а «Олег» и «договор» ничего своего не находили: искали только
// комнаты, задачи, дневник, статьи, покупки и фото. Теперь одинаково находится любая запись — словами AppSearch.swift:
// в любом падеже («Олегу»), без «ё», с опечаткой, по виду записи («чек Леруа», «акт кухня», «замечание 3»).
// Слова записей разбираются один раз, когда открыли поиск, и не на главном потоке (RecordSearch+App.swift); буква запроса
// только сверяется с ними. Чистый Foundation, проверяется тестами (Tests/HomeRecords).

/// Своя запись, которую нашёл поиск.
struct FoundRecord: Identifiable, Equatable, Sendable {
    enum Kind: Int, CaseIterable, Sendable {
        case person, object, room, task, remark, act, report, job, contract, payment, receipt, article, purchase, request, estimate, calculation, photo, diary

        /// Как этот вид записи называют — вместе с именем находит «чек Леруа». Фразы через запятую.
        fileprivate func words(_ language: String) -> String {
            let (ru, en, es, zh): (String, String, String, String)
            switch self {
            case .person: (ru, en, es, zh) = ("мастер, контакт, телефон", "master, contact, phone, contractor", "profesional, contacto, teléfono", "师傅, 联系人, 电话")
            case .object: (ru, en, es, zh) = ("объект, адрес", "project, address", "proyecto, obra, dirección", "项目, 地址")
            case .room: (ru, en, es, zh) = ("комната", "room", "habitación", "房间")
            case .task: (ru, en, es, zh) = ("задача, дело", "task, to do", "tarea", "任务")
            case .remark: (ru, en, es, zh) = ("замечание, дефект", "issue, defect", "observación, defecto", "问题, 缺陷")
            case .act: (ru, en, es, zh) = ("акт, приёмка", "acceptance report, act", "acta, recepción", "验收报告, 验收单")
            case .report: (ru, en, es, zh) = ("отчёт", "report", "informe", "报告")
            case .job: (ru, en, es, zh) = ("работа, график", "job, schedule", "trabajo, calendario", "施工, 进度")
            case .contract: (ru, en, es, zh) = ("договор, контракт, подряд, соглашение, гарантия, неустойка", "contract, agreement, warranty", "contrato, acuerdo, garantía", "合同, 协议, 保修")
            case .payment: (ru, en, es, zh) = ("платёж, оплата, договор", "payment, contract", "pago, contrato", "付款, 合同")
            case .receipt: (ru, en, es, zh) = ("чек, магазин", "receipt, store", "ticket, recibo, tienda", "收据, 小票, 商店")
            case .article: (ru, en, es, zh) = ("трата, расход, статья, бюджет", "expense, spending, budget", "gasto, presupuesto", "支出, 预算")
            case .purchase: (ru, en, es, zh) = ("покупка, закупка, купить", "purchase, buy", "compra, comprar", "采购, 购买")
            case .request: (ru, en, es, zh) = ("цены мастеров, запрос цен, предложение", "quotes, price request", "precios, solicitud", "报价, 询价")
            case .estimate: (ru, en, es, zh) = ("смета", "estimate", "presupuesto", "预算")
            case .calculation: (ru, en, es, zh) = ("расчёт", "calculation", "cálculo", "计算")
            case .photo: (ru, en, es, zh) = ("фото, снимок", "photo, picture", "foto", "照片")
            case .diary: (ru, en, es, zh) = ("дневник, запись, договорённость", "diary, note", "diario, nota", "日志, 笔记")
            }
            // По‑русски находят с любым языком приложения.
            return language.hasPrefix("es") ? ru + ", " + es : language.hasPrefix("zh") ? ru + ", " + zh : language.hasPrefix("en") ? ru + ", " + en : ru
        }

        var section: Section {
            switch self {
            case .person: return .people
            case .object: return .objects
            case .room: return .rooms
            case .task, .remark, .report, .job: return .works
            case .act, .contract, .request, .estimate, .calculation: return .papers
            case .payment, .receipt, .article: return .money
            case .purchase: return .purchases
            case .photo: return .photos
            case .diary: return .diary
            }
        }

        /// Ролик строки — `shelf-<clip>`.
        var clip: String {
            switch self {
            case .person: return "team"
            case .object: return "house"
            case .room: return "apartment"
            case .task: return "hammer"
            case .remark: return "remarks"
            case .act: return "shield"
            case .report, .photo: return "photo"
            case .job: return "cal"
            case .contract, .estimate: return "docs"
            case .payment: return "pay"
            case .receipt: return "receipt"
            case .article: return "passport"
            case .purchase: return "cart"
            case .request: return "crew"
            case .calculation: return "calc"
            case .diary: return "remarks"
            }
        }
    }

    /// Раздел найденного: чип над списком и заголовок. `title` — русский ключ.
    enum Section: Int, CaseIterable, Sendable {
        case people, objects, rooms, works, papers, money, purchases, photos, diary

        var title: String {
            switch self {
            case .people: return "Люди"
            case .objects: return "Объекты"
            case .rooms: return "Комнаты"
            case .works: return "Работы и задачи"
            case .papers: return "Документы"
            case .money: return "Деньги"
            case .purchases: return "Закупка"
            case .photos: return "Фото"
            case .diary: return "Дневник"
            }
        }
    }

    let id: String
    let kind: Kind
    /// Уже переведено; имя, название задачи и подпись — как их ввёл человек.
    let title: String
    var detail = ""
    let open: AppSpot
    /// Чья запись: выбрать этот объект и только потом открыть. nil — ничья (книга мастеров, смета без объекта).
    var object: UUID? = nil
    /// Имя объекта — если это не открытый.
    var objectName: String? = nil
    /// Можно сразу позвонить.
    var phone: String? = nil
    var date: Date? = nil
}

struct RecordSearch {
    /// Объект со своими записями. `isOpen` — открыт сейчас: его записи первые; `inArchive` — в конце, с подписью.
    struct Place {
        var workspace: ProjectWorkspace
        var name: String
        var purchases: ShoppingList?
        var isOpen = false
        var inArchive = false
    }

    struct Found {
        var records: [FoundRecord] = []
        /// Точного нет — простили опечатку.
        var typo = false

        /// По разделам — в том порядке, в каком нашлись лучшие.
        var sections: [(section: FoundRecord.Section, records: [FoundRecord])] {
            var order: [FoundRecord.Section] = []
            for record in records where !order.contains(record.kind.section) { order.append(record.kind.section) }
            return order.map { section in (section, records.filter { $0.kind.section == section }) }
        }
    }

    private struct Entry {
        let record: FoundRecord
        /// Название, пояснение и вид записи: сказали «чек» — чеки выше фото с подписью «Чек».
        let texts: [(words: [SearchWord], weight: Int)]
        /// 0 — открытый объект и общее, 1 — другие объекты, 2 — архив.
        let place: Int
    }

    private var entries: [Entry] = []
    private let language: String
    private let tr: (String) -> String
    /// Слова вида записи — одни на все записи этого вида.
    private let kinds: [FoundRecord.Kind: [SearchWord]]
    /// Больше строк одного вида из одного объекта не показываем.
    static let limit = 30

    /// `translate` — перевод русского ключа на язык приложения, `language` — его код («ru», «en», «es», «zh-Hans»).
    init(language: String = "ru", translate: @escaping (String) -> String = { $0 }) {
        self.language = language
        tr = translate
        kinds = Dictionary(uniqueKeysWithValues: FoundRecord.Kind.allCases.map { ($0, SearchText.words($0.words(language)).map { SearchWord($0) }) })
    }

    // MARK: Что ищем

    /// Любая запись. `also` — слова, которых в строке не видно: номер, исполнитель, что куплено.
    mutating func add(_ record: FoundRecord, also: [String] = [], place: Int = 0) {
        func words(_ list: [String]) -> [SearchWord] { list.flatMap { SearchText.words($0) }.map { SearchWord($0) } }
        entries.append(Entry(record: record, texts: [(words([record.title]), 100), (words([record.detail] + also), 40), (kinds[record.kind] ?? [], 110)], place: place))
    }

    /// Всё, что лежит в объекте. `known` — люди из книги мастеров: они уже добавлены, второй раз из команды не нужны.
    mutating func add(_ place: Place, known: Set<UUID> = []) {
        let object = place.workspace, rank = place.isOpen ? 0 : place.inArchive ? 2 : 1
        var name: String?
        if !place.isOpen { name = place.inArchive ? place.name + " · " + tr("в архиве") : place.name }
        let rooms = Dictionary(object.floorPlans.map { ($0.id, tr($0.name)) }, uniquingKeysWith: { first, _ in first })
        func line(_ bits: String?...) -> String { bits.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " · ") }
        func due(_ date: Date?) -> String? { date.map { String(format: tr("срок %@"), NextStep.day($0)) } }
        func money(_ sum: Double) -> String? { abs(sum) >= 0.5 ? CalculationEngine.money(sum) : nil }
        func put(_ kind: FoundRecord.Kind, _ id: String, _ title: String, _ detail: String, _ open: AppSpot, phone: String? = nil, date: Date? = nil, also: [String] = []) {
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            add(FoundRecord(id: "\(kind)-\(object.id.uuidString)-\(id)", kind: kind, title: title, detail: detail, open: open, object: object.id, objectName: name,
                            phone: phone, date: date), also: also, place: rank)
        }

        if object.id != Self.loose { put(.object, "self", place.name, object.passport.address, .object(object.id), also: [object.passport.notes]) }
        for member in object.team ?? [] where !(member.contactID.map(known.contains) ?? false) {
            put(.person, member.id.uuidString, member.name, line(tr(Self.role(member.role)), member.note), .team, phone: member.phone)
        }
        for plan in object.floorPlans { put(.room, plan.id.uuidString, tr(plan.name), Units.area(plan.area), .room(plan.id, .dims), date: plan.createdAt) }
        for task in object.tasks {
            put(.task, task.id.uuidString, tr(task.title), line(task.assignee, task.status == .done ? tr("Готово") : due(task.dueDate)), .task(task.id),
                date: task.dueDate ?? task.createdAt, also: [task.notes])
        }
        if let book = object.works {
            for remark in book.remarks {
                put(.remark, remark.id.uuidString, remark.title, line(String(format: tr("Замечание %lld"), remark.number), remark.roomID.flatMap { rooms[$0] } ?? tr(remark.room), remark.assignee, due(remark.due)),
                    .remark(remark.id), date: remark.createdAt, also: [remark.place, remark.detail, remark.fixNote, remark.returnNote])
            }
            for act in book.acts {
                put(.act, act.id.uuidString, String(format: tr("Акт: %@"), tr(act.room.isEmpty ? (object.passport.kind ?? .house).wholeTitle : act.room)), line(act.executor, tr(act.refused ? "не принято" : act.signedByBoth ? "подписан" : "ждёт подписи")), .act(act.id),
                    date: act.ownerSignedAt ?? act.executorSignedAt, also: [act.works, act.verdict])
            }
            for contract in book.contracts {
                put(.contract, contract.id.uuidString, contract.documentTitle, contract.documentNote(money: { CalculationEngine.money($0) }, day: { NextStep.day($0) }),
                    .contract(contract.id), date: contract.signedAt ?? contract.createdAt, also: contract.works.flatMap { [$0.title, $0.place] })
            }
            for report in book.reports {
                put(.report, report.id.uuidString, String(format: tr("Отчёт за %@"), NextStep.day(report.date)), line(report.author, report.lines.first?.title), .report(report.id),
                    date: report.date, also: report.lines.map(\.title) + [report.needs, report.tomorrow])
            }
            for job in book.schedule {
                put(.job, job.id.uuidString, tr(job.title), line(job.place, job.assignee, Calendar.current.isDate(job.start, inSameDayAs: job.end) ? NextStep.day(job.start) : NextStep.day(job.start) + " – " + NextStep.day(job.end)), .work(job.id), date: job.start, also: [job.note])
            }
        }
        let amounts = object.paymentAmounts
        for (index, stage) in (object.paymentStages ?? []).enumerated() {
            let who = stage.payee.trimmingCharacters(in: .whitespaces)
            put(.payment, stage.id.uuidString, String(format: tr("Платёж: %@"), who.isEmpty ? tr(stage.title) : who),
                line(who.isEmpty ? nil : tr(stage.title), index < amounts.count ? money(amounts[index]) : nil, object.paymentPaid(stage) != nil ? tr("оплачено") : due(stage.due)),
                .payment(stage.id), date: stage.due, also: [stage.title, stage.condition])
        }
        for receipt in object.money?.receipts ?? [] {
            let store = receipt.storeName.trimmingCharacters(in: .whitespaces)
            put(.receipt, receipt.id.uuidString, store.isEmpty ? tr("Чек") : store, line(money(receipt.total), NextStep.day(receipt.date ?? receipt.createdAt)), .receipts,
                date: receipt.date ?? receipt.createdAt, also: [receipt.fd, receipt.what])
        }
        // Статью находят и по её тратам: «плитка в ванную», «Олегу».
        let spends = Dictionary(grouping: object.money?.spends ?? [], by: \.itemID)
        for item in object.budgetItems {
            put(.article, item.id, tr(item.title), line(item.actual >= 0.5 ? String(format: tr("потрачено %@"), CalculationEngine.money(item.actual)) : nil,
                                                       item.planned >= 0.5 ? String(format: tr("из %@"), CalculationEngine.money(item.planned)) : nil), .spending,
                also: (spends[item.id] ?? []).flatMap { [$0.what, $0.payee] })
        }
        for item in place.purchases?.items ?? [] {
            // `buyText` хранит форматы чисел для главного потока — здесь фон, поэтому количество пишем сами.
            put(.purchase, item.id.uuidString, tr(item.name), line(CalculationEngine.format(item.quantity) + " " + tr(item.unit), item.status == .bought ? tr("куплено") : nil), .shopping,
                date: item.boughtAt ?? item.addedAt, also: [item.note, item.storeName ?? "", item.article ?? ""])
        }
        for photo in object.projectPhotos where !photo.caption.isEmpty {
            put(.photo, photo.id.uuidString, tr(photo.caption), line(photo.roomID.flatMap { rooms[$0] }, NextStep.day(photo.createdAt)), .file("projectPhoto:" + photo.filename), date: photo.createdAt)
        }
        for entry in object.diary { put(.diary, entry.id.uuidString, entry.text, NextStep.day(entry.date), .diary, date: entry.date) }
    }

    /// Тот же номер, что `AppStore.looseWorkID`: у «Без объекта» самого себя в найденном нет.
    static let loose = UUID(uuidString: "00000000-0000-4000-8000-0000000000AA")

    /// Роль человека из команды — русский ключ; своя подпись остаётся как есть.
    static func role(_ raw: String) -> String {
        let names = ["master": "Мастер", "brigade": "Бригада", "foreman": "Прораб / технадзор", "designer": "Дизайнер", "store": "Магазин",
                     "supplier": "Поставщик", "management": "УК / ТСЖ", "other": ""]
        return names[raw] ?? raw
    }

    // MARK: Найти

    func find(_ text: String) -> Found {
        let query = SearchQuery(text)
        guard !query.isEmpty else { return Found() }
        let exact = ranked(query, typos: false)
        if !exact.isEmpty { return Found(records: exact) }
        return Found(records: ranked(query, typos: true), typo: true)
    }

    /// Сначала открытый объект и общее, потом остальные; внутри — лучше подошло, новее.
    private func ranked(_ query: SearchQuery, typos: Bool) -> [FoundRecord] {
        // Одна буква — только начала названий: в пояснениях на неё начинается всё.
        let one = query.terms.count == 1 && query.terms[0].word.text.count == 1 && !query.terms[0].word.solid
        var hits: [(entry: Entry, score: Int, index: Int)] = []
        for (index, entry) in entries.enumerated() {
            let score = Self.score(query, one ? Array(entry.texts.prefix(1)) : entry.texts, typos: typos)
            // Назвали имя — сначала сам человек, потом его дела: «Олегу» есть и в задаче «Позвонить Олегу».
            if score > 0 { hits.append((entry, score + (entry.record.kind == .person ? 20 : 0), index)) }
        }
        hits.sort { a, b in
            if a.entry.place != b.entry.place { return a.entry.place < b.entry.place }
            if a.score != b.score { return a.score > b.score }
            let one = a.entry.record, two = b.entry.record
            if one.kind != two.kind { return one.kind.rawValue < two.kind.rawValue }
            return one.date == two.date ? a.index < b.index : (one.date ?? .distantPast) > (two.date ?? .distantPast)
        }
        var shown: [String: Int] = [:]
        return hits.compactMap { hit in
            let record = hit.entry.record, key = "\(record.kind)-" + (record.object?.uuidString ?? "")
            shown[key, default: 0] += 1
            return shown[key, default: 0] <= Self.limit ? record : nil
        }
    }

    /// Каждое значимое слово запроса есть в записи: в названии — лучше, в пояснении — слабее.
    private static func score(_ query: SearchQuery, _ texts: [(words: [SearchWord], weight: Int)], typos: Bool) -> Int {
        var total = 0
        for term in query.terms {
            var best = 0
            for text in texts {
                var level = 0
                for word in text.words { level = max(level, SearchQuery.level(term, word, typos: typos)) }
                if level > 0 { best = max(best, text.weight + level * 8) }
            }
            if best == 0, !term.weak { return 0 }
            total += term.weak ? best / 4 : best
        }
        return total
    }
}
