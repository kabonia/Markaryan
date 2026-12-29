import Foundation

// MARK: - Черновик предложения заказчику: правки не теряются, выданное можно изменить
//
// Всё, что человек вписал в предложение (номер, заказчик, наценка, свои цены, этапы, сроки), лежит файлом рядом с выданными, а не на
// экране: лист случайно закрыли — полчаса правок на месте. Самой сметы в черновике нет: она живёт отдельно и меняется, поэтому
// правка помнит свою строку (раздел, работа, единица) и находит её в сегодняшней смете, а не достаётся чужой. У выданного — другое
// дело: смета, по которой его выдали, лежит вместе с ним — «Изменить и выдать новое» начинается с того, что видел заказчик.

struct ProposalDraft: Codable, Equatable {
    /// Правка строки: чья она и что вписано.
    struct Line: Codable, Hashable {
        var section: String
        var name: String
        var unit: String
        /// Которая по счёту из одинаковых строк раздела.
        var copy = 0
        var edit = ProposalEdits.Item()
    }

    /// Пустой номер — следующий по порядку: к другому открытию прежний уже может быть занят.
    var details: ProposalDetails
    var markup: Double = 0
    var taxMode: TaxMode? = nil
    var lines: [Line] = []
    /// Смета выданного предложения; у черновика — nil.
    var base: DocEstimateResult? = nil
}

extension ProposalDraft {
    /// То, что на экране. `waiting` — правки строк, которых сейчас нет в смете; `next` — номер, который предлагает счётчик.
    init(_ details: ProposalDetails, _ edits: ProposalEdits, of result: DocEstimateResult, waiting: [Line] = [], next: String) {
        self.details = details
        if details.number.trimmed == next { self.details.number = "" }
        markup = edits.markup
        taxMode = edits.taxMode
        for (key, row) in Self.rows(of: result) {
            guard let edit = edits.items[key] else { continue }
            var line = row
            line.edit = edit
            lines.append(line)
        }
        lines += waiting
    }

    // Чего в файле нет — по умолчанию: старые черновики открываются и после новых полей.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        details = (try? c.decodeIfPresent(ProposalDetails.self, forKey: .details)) ?? ProposalDetails(number: "")
        markup = (try? c.decodeIfPresent(Double.self, forKey: .markup)) ?? 0
        taxMode = (try? c.decodeIfPresent(TaxMode.self, forKey: .taxMode)) ?? nil
        lines = (try? c.decodeIfPresent([Line].self, forKey: .lines)) ?? []
        base = (try? c.decodeIfPresent(DocEstimateResult.self, forKey: .base)) ?? nil
    }

    /// Строки сметы по порядку: ключ правки (`ProposalEdits.key`) и сама строка.
    static func rows(of result: DocEstimateResult) -> [(key: String, line: Line)] {
        var seen: [Line: Int] = [:]
        var out: [(key: String, line: Line)] = []
        for (s, section) in result.sections.enumerated() {
            for (i, work) in section.items.enumerated() {
                var line = Line(section: section.title, name: work.name, unit: work.unit)
                let copy = seen[line, default: 0]
                seen[line] = copy + 1
                line.copy = copy
                out.append((ProposalEdits.key(section: s, item: i), line))
            }
        }
        return out
    }

    /// Правки — на сегодняшнюю смету. Строки больше нет («не считаем», комнату убрали) — правка ждёт в `waiting` и вернётся вместе с
    /// ней. Раздел назвали иначе — узнаём по работе, если такая в смете одна.
    func edits(on result: DocEstimateResult) -> (edits: ProposalEdits, waiting: [Line]) {
        var edits = ProposalEdits(markup: markup, taxMode: taxMode), waiting: [Line] = []
        let rows = Self.rows(of: result)
        let exact = Dictionary(rows.map { ($0.line, $0.key) }, uniquingKeysWith: { first, _ in first })
        var late: [Line] = []
        for line in lines {
            var bare = line
            bare.edit = ProposalEdits.Item()
            if let key = exact[bare] { edits.items[key] = line.edit } else { late.append(line) }
        }
        for line in late {
            let same = rows.filter { $0.line.name == line.name && $0.line.unit == line.unit }
            if same.count == 1, let key = same.first?.key, edits.items[key] == nil { edits.items[key] = line.edit } else { waiting.append(line) }
        }
        return (edits, waiting)
    }
}

// MARK: - Лист предложения

/// Открытый лист: что на нём и куда это писать. Экран меняет `details` и `edits`, а `save()` зовёт с паузой и при закрытии.
struct ProposalForm: Equatable {
    /// Смета, к которой правки: у нового предложения — сегодняшняя, у «Изменить и выдать новое» — та, что была у выданного.
    var result: DocEstimateResult { details.furniture ? furnished ?? plain : plain }
    private let plain: DocEstimateResult
    /// Та же смета с мебелью дизайна последним разделом; nil — мебели нет.
    let furnished: DocEstimateResult?
    /// Имя черновика (`ProposalDraftStore`).
    let key: String
    let next: String
    var details: ProposalDetails
    var edits: ProposalEdits
    /// Правки строк, которых сейчас нет в смете: в суммы не идут, но и не пропадают.
    private(set) var waiting: [ProposalDraft.Line]
    /// Чистый лист — к нему возвращает «Начать заново».
    private var clean: ProposalDraft

    /// `saved` — черновик, если он есть. `taken` — номер уже выдан: берём следующий, иначе новое стёрло бы прежнее.
    init(_ result: DocEstimateResult, furnished: DocEstimateResult? = nil, key: String, clean: ProposalDraft, saved: ProposalDraft? = nil, next: String, taken: (String) -> Bool = { _ in false }) {
        plain = result; self.furnished = furnished; self.key = key; self.next = next
        let result = (saved ?? clean).details.furniture ? furnished ?? result : result
        let first = clean.edits(on: result)
        self.clean = ProposalDraft(clean.details, first.edits, of: result, next: next)
        details = (saved ?? clean).details
        if details.number.trimmed.isEmpty || taken(details.number.trimmed) { details.number = next }
        (edits, waiting) = saved?.edits(on: result) ?? (first.edits, [])
    }

    /// «С мебелью из дизайна»: правки остальных строк на месте, правки мебели ждут её возвращения.
    mutating func setFurniture(_ on: Bool) {
        let now = draft
        details.furniture = on
        (edits, waiting) = now.edits(on: result)
    }

    /// Смета с правками: из неё PDF, таблица, этапы оплаты и сроки.
    var current: DocEstimateResult { edits.applied(to: result) }
    var draft: ProposalDraft { ProposalDraft(details, edits, of: result, waiting: waiting, next: next) }
    /// Есть что сохранить — и что сбросить кнопкой «Начать заново».
    var isChanged: Bool { draft != clean }

    @discardableResult
    func save() -> Bool {
        guard isChanged else { ProposalDraftStore.clear(key); return true }
        return ProposalDraftStore.save(draft, key)
    }

    mutating func restart() {
        details = clean.details
        if details.number.isEmpty { details.number = next }
        (edits, waiting) = (clean.edits(on: result).edits, [])
        save()
    }

    /// Выдано. По смете — правки остаются: заказчик попросит скидку, и начинать не придётся. У изменённого выданного рабочий черновик
    /// больше не нужен: всё лежит у нового.
    mutating func issued() {
        guard ProposalDraftStore.isIssued(key) else { return }
        clean = draft
        save()
    }
}

// MARK: - Где лежит

enum ProposalDraftStore {
    /// Готовая смета — её номер; смета объекта и цена дизайна комнаты — свои имена.
    static func object(_ id: UUID) -> String { "object-" + id.uuidString }
    static func room(_ id: UUID) -> String { "room-" + id.uuidString }
    /// «Изменить» или «Сделать копию» выданного: правки до новой выдачи.
    static func issued(_ id: UUID, copy: Bool = false) -> String { (copy ? "copy-" : "issued-") + id.uuidString }
    static func isIssued(_ key: String) -> Bool { key.hasPrefix("issued-") || key.hasPrefix("copy-") }

    /// Имя файла: буквы и цифры, остальное — дефисом. Номер сметы приходит с сервера — в путь он как есть не идёт.
    private static func file(_ key: String) -> URL {
        let name = String(key.prefix(80).map { $0.isLetter || $0.isNumber ? $0 : "-" })
        return ProposalRecord.folder.appendingPathComponent("Drafts", isDirectory: true).appendingPathComponent(name + ".json")
    }

    static func load(_ key: String) -> ProposalDraft? {
        (try? Data(contentsOf: file(key))).flatMap { try? JSONDecoder().decode(ProposalDraft.self, from: $0) }
    }

    /// Не записалось — false: «Сохранено» не писать.
    @discardableResult
    static func save(_ draft: ProposalDraft, _ key: String) -> Bool {
        let url = file(key)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = data(draft) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    static func clear(_ key: String) { try? FileManager.default.removeItem(at: file(key)) }

    /// Одинаковые черновики — одинаковые байты: по ним видно, что предложение не меняли.
    static func data(_ draft: ProposalDraft) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(draft)
    }
}

// MARK: - Выдали

extension ProposalRecord {
    /// Запись о выданном: PDF, таблица и то, чем предложение можно изменить, — копиями рядом. К PDF добавили таблицу, ничего не
    /// меняя, — та же запись; поменяли и выдали под тем же номером — новая, `ProposalHistoryStore.add` уберёт прежнюю.
    static func issued(_ form: ProposalForm, pdf: URL? = nil, table: URL? = nil, before records: [ProposalRecord], date: Date = Date()) -> ProposalRecord {
        let number = form.details.number.trimmed
        var record = ProposalRecord(number: number, date: date, estimateTitle: form.result.title, customer: form.details.customer,
                                    total: form.current.totals.typical.total)
        // Изменили выданное — смета та же, что была у него.
        let origin = records.first { form.key.hasSuffix($0.id.uuidString) }
        record.source = ProposalDraftStore.isIssued(form.key) ? origin?.source : form.key
        if let same = Self.same(form, in: records) {
            record.id = same.id
            (record.pdfFile, record.tableFile, record.draftFile) = (same.pdfFile, same.tableFile, same.draftFile)
            (record.link, record.signs, record.answer) = (same.link, same.signs, same.answer)
        } else if let bytes = Self.bytes(form) {
            record.draftFile = keep(bytes, number: number, ext: "json")
        }
        if let pdf, let file = keepPDF(pdf, number: number) { record.pdfFile = file }
        if let table, let data = try? Data(contentsOf: table), let file = keep(data, number: number, ext: table.pathExtension) { record.tableFile = file }
        return record
    }

    /// Правки вместе со сметой: по ним видно, что предложение не меняли, и из них же его меняют.
    private static func bytes(_ form: ProposalForm) -> Data? {
        var draft = ProposalDraft(form.details, form.edits, of: form.result, next: "")
        draft.base = form.result
        return ProposalDraftStore.data(draft)
    }

    /// Запись о том же самом предложении: под этим номером и без единой правки.
    static func same(_ form: ProposalForm, in records: [ProposalRecord]) -> ProposalRecord? {
        guard let was = records.first(where: { $0.number == form.details.number.trimmed }), let bytes = bytes(form),
              was.draftURL.flatMap({ try? Data(contentsOf: $0) }) == bytes else { return nil }
        return was
    }

    /// Заказчик подписал: на странице или на этом iPhone.
    var isSigned: Bool { signs?.client != nil || link?.state.signed != nil }

    /// Под каким номером выдать файл. Подписанное и то, что заказчик ещё открывает по ссылке, изменённое не заменяет: ему — следующий.
    static func number(for form: ProposalForm, in records: [ProposalRecord], next: String) -> String {
        let number = form.details.number.trimmed
        guard let was = records.first(where: { $0.number == number }), was.isSigned || was.link?.isOver() == false else { return number }
        return same(form, in: records) == nil ? next : number
    }

    /// Страница под этим номером: та же, если на ней всё то же самое, или новая вместо прежней (`instead` пора закрыть). Подписанное
    /// остаётся как есть — новая уходит под следующим номером.
    enum Page: Equatable { case same(ProposalLink), new(number: String, instead: ProposalLink?) }

    static func page(_ number: String, mark: String, in records: [ProposalRecord], next: String) -> Page {
        guard let was = records.first(where: { $0.number == number }) else { return .new(number: number, instead: nil) }
        let link = was.link.flatMap { $0.isOver() ? nil : $0 }
        if let link, link.mark == mark, link.state.signed != nil || link.validTo.map({ $0 > Date() }) ?? true { return .same(link) }
        return was.isSigned ? .new(number: next, instead: nil) : .new(number: number, instead: link)
    }

    /// Чем изменить: правки и смета, по которой выдали. Старая запись — nil, у неё только PDF.
    var draft: ProposalDraft? {
        guard let url = draftURL, let data = try? Data(contentsOf: url), let draft = try? JSONDecoder().decode(ProposalDraft.self, from: data) else { return nil }
        return draft.base == nil ? nil : draft
    }

    /// Смета, которую подписал заказчик: с правками и ценами выбранного варианта.
    func signedPaper(_ tier: ProposalTier? = nil) -> (result: DocEstimateResult, details: ProposalDetails)? {
        guard let draft, let base = draft.base else { return nil }
        var result = draft.edits(on: base).edits.applied(to: base), details = draft.details
        details.number = number
        if let tier {
            result = ProposalTiers.apply(tier, to: result)
            result.title += " (" + tier.title + ")"
        }
        return (result, details)
    }

    /// «Изменить и выдать новое» и «Сделать копию» (без заказчика): номер — следующий.
    func reopened(copy: Bool = false, next: String, taken: (String) -> Bool = { _ in false }) -> ProposalForm? {
        guard var clean = draft, let base = clean.base else { return nil }
        clean.base = nil
        clean.details.number = ""
        if copy { clean.details.customer = ProposalCustomer() }
        let key = ProposalDraftStore.issued(id, copy: copy)
        return ProposalForm(base, key: key, clean: clean, saved: ProposalDraftStore.load(key), next: next, taken: taken)
    }

    /// Журнал с новой записью первой. Под тем же номером прежнее предложение уходит; старше `limit` — тоже.
    static func adding(_ record: ProposalRecord, to list: [ProposalRecord], limit: Int) -> [ProposalRecord] {
        Array(([record] + list.filter { $0.number != record.number }).prefix(limit))
    }

    /// Стереть файлы записей, которых больше нет в журнале, и их рабочие черновики.
    static func sweep(_ old: [ProposalRecord], kept: [ProposalRecord]) {
        let used = Set(kept.flatMap(\.fileNames)), ids = Set(kept.map(\.id))
        for record in old {
            for name in record.fileNames where !used.contains(name) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
            guard !ids.contains(record.id) else { continue }
            for copy in [false, true] { ProposalDraftStore.clear(ProposalDraftStore.issued(record.id, copy: copy)) }
        }
    }
}

#if canImport(UIKit)
extension ProposalForm {
    /// Предложение по смете: черновик, если он есть, или чистый лист. `key` — номер готовой сметы; у сметы объекта и цены дизайна —
    /// `ProposalDraftStore.object`, `.room`.
    static func open(_ result: DocEstimateResult, furnished: DocEstimateResult? = nil, key: String) -> ProposalForm {
        let history = ProposalHistoryStore.shared
        let clean = ProposalDetails.clean(for: result, profile: ProposalProfileStore.shared.profile, customer: history.customer(forEstimate: result.title, source: key))
        return ProposalForm(result, furnished: furnished, key: key, clean: ProposalDraft(details: clean), saved: ProposalDraftStore.load(key), next: ProposalNumbering.peek(), taken: history.isIssued)
    }

    /// Выданное — заново. nil — старая запись: у неё только PDF.
    static func reopen(_ record: ProposalRecord, copy: Bool = false) -> ProposalForm? {
        record.reopened(copy: copy, next: ProposalNumbering.peek(), taken: ProposalHistoryStore.shared.isIssued)
    }
}
#endif

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
