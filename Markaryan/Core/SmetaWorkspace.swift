import Foundation

// MARK: - Рабочие настройки сметы: кто что покупает, договор, поставки, свои сроки этапов.
// Лежит в своей папке рядом со сметами: Documents/doc-estimates/smeta/<id>.json (файлы DocEstimateCenter не трогаем).
// Смету удалили — настройки удаляются вместе с ней (DocEstimateCenter.delete → remove); prune по DocEstimateCenter.hasResult
// при следующей загрузке добирает то, что осталось (например, от старых версий).

struct SmetaWorkspace: Codable, Equatable {
    var rules = SupplyRules()
    /// Ключ материала → кто покупает (выбрано вручную).
    var overrides: [String: SupplyParty] = [:]
    var terms: ContractTerms?
    var deliveries: [Delivery] = []
    /// rawValue этапа → рабочих дней (вместо расчёта).
    var stageDays: [String: Int] = [:]
    /// Поставки уже предложены из закупки (чтобы удалённые не возвращались).
    var deliveriesSeeded = false
    /// Состав сметы: что в итоге, что опцией, что «не надо», и налоговый режим пересчёта (`EstimateScope`).
    var scope = EstimateScope()

    var dayOverrides: [SmetaStage: Int] {
        Dictionary(uniqueKeysWithValues: stageDays.compactMap { key, value in SmetaStage(rawValue: key).map { ($0, value) } })
    }

    init() {}

    init(from decoder: Decoder) throws {
        // Терпимо к старым и неполным файлам: каждое поле — по отдельности.
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rules = (try? c.decode(SupplyRules.self, forKey: .rules)) ?? SupplyRules()
        overrides = (try? c.decode([String: SupplyParty].self, forKey: .overrides)) ?? [:]
        terms = try? c.decode(ContractTerms.self, forKey: .terms)
        deliveries = (try? c.decode([Delivery].self, forKey: .deliveries)) ?? []
        stageDays = (try? c.decode([String: Int].self, forKey: .stageDays)) ?? [:]
        deliveriesSeeded = (try? c.decode(Bool.self, forKey: .deliveriesSeeded)) ?? false
        scope = (try? c.decode(EstimateScope.self, forKey: .scope)) ?? EstimateScope()
    }
}

enum SmetaWorkspaceStore {
    static let suffix = ".json"

    /// Documents/doc-estimates/smeta.
    static func folder(documents: URL) -> URL {
        documents.appendingPathComponent("doc-estimates", isDirectory: true).appendingPathComponent("smeta", isDirectory: true)
    }

    static func url(id: String, folder: URL) -> URL { folder.appendingPathComponent(id + suffix) }

    static func load(id: String, folder: URL) -> SmetaWorkspace {
        guard let data = try? Data(contentsOf: url(id: id, folder: folder)) else { return SmetaWorkspace() }
        return (try? decoder.decode(SmetaWorkspace.self, from: data)) ?? SmetaWorkspace()
    }

    static func save(_ workspace: SmetaWorkspace, id: String, folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let data = try? encoder.encode(workspace) else { return }
        try? data.write(to: url(id: id, folder: folder), options: .atomic)
    }

    static func remove(id: String, folder: URL) {
        try? FileManager.default.removeItem(at: url(id: id, folder: folder))
    }

    /// Удаляет настройки смет, которых больше нет (`exists` — DocEstimateCenter.hasResult или смета ещё считается).
    @discardableResult
    static func prune(folder: URL, exists: (String) -> Bool) -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var removed = 0
        for name in files where name.hasSuffix(suffix) {
            let id = String(name.dropLast(suffix.count))
            if !exists(id) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
                removed += 1
            }
        }
        return removed
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }
    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
