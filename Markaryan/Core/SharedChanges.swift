import Foundation

// MARK: - Что поменяли другие: сравнение до и после обмена, «Вернуть»
// Обмен сливает правки по одной записи, и у каждой своя отметка времени. Сравниваем только записи, чья отметка пришла новее нашей:
// их поменял другой человек. Запоминаем, как было, — и возвращаем, если с тех пор запись не трогали. Возврат — обычная правка: её
// увидят и остальные. Проверка — Tests/Works.

extension SharedChange {
    /// Одна разновидность записей: как прочитать, вернуть и назвать.
    private struct Slot {
        var prefix: String
        var read: (ProjectWorkspace, String) -> Data?
        var write: (inout ProjectWorkspace, String, Data?) -> Void
        var title: (ProjectWorkspace, String) -> String?
    }

    /// До скольких байт запись помним целиком; тяжелее (комната со сканом) — видно, но не вернуть.
    static let heaviest = 400_000

    // MARK: Найти

    static func find(before: ProjectWorkspace, after: ProjectWorkspace, log: [AccessEdit], now: Date = Date()) -> [SharedChange] {
        var out: [SharedChange] = []
        let old = before.stamps ?? [:], gone = before.deletedIDs ?? [:]
        func newer(_ stamps: [String: Date]?, _ mine: [String: Date], _ other: [String: Date]) -> [String] {
            (stamps ?? [:]).filter { key, at in at > (mine[key] ?? .distantPast) && at > (other[key] ?? .distantPast) }.map(\.key).sorted()
        }
        for (keys, removed) in [(newer(after.stamps, old, gone), false), (newer(after.deletedIDs, gone, old), true)] {
            for key in keys {
                guard let slot = slot(of: key), let id = suffix(key, slot) else { continue }
                let was = slot.read(before, id), became = slot.read(after, id)
                guard was != became, let title = slot.title(removed || became == nil ? before : after, id) else { continue }
                let by = AccessFeed.author(of: key, removed: removed, in: log)
                let stamp = (removed ? after.deletedIDs : after.stamps)?[key] ?? now
                // Время правки — с телефона автора; журнал сервера точнее.
                var change = SharedChange(key: key, kind: was == nil ? .added : became == nil ? .removed : .changed, title: words(key, title, before, after, id), at: min(by?.at ?? stamp, now))
                change.name = by?.name ?? ""
                change.owner = by?.owner ?? false
                change.before = was.flatMap { $0.count > heaviest ? nil : $0 }
                change.after = Data("\(stamp.timeIntervalSinceReferenceDate)".utf8)
                change.undone = was != nil && change.before == nil
                out.append(change)
            }
        }
        return out.sorted { $0.at > $1.at }
    }

    // MARK: Вернуть

    /// Объект с возвращённой записью; nil — её с тех пор меняли, или вернуть нечего.
    func reverted(in workspace: ProjectWorkspace, now: Date = Date()) -> ProjectWorkspace? {
        guard !undone, let slot = Self.slot(of: key), let id = Self.suffix(key, slot) else { return nil }
        let stamp = kind == .removed ? workspace.deletedIDs?[key] : workspace.stamps?[key]
        guard let stamp, after == Data("\(stamp.timeIntervalSinceReferenceDate)".utf8) else { return nil }
        var next = workspace
        slot.write(&next, id, before)
        // Вариант дизайна, который второй успел добавить, остаётся рядом: за него платили. Выбран снова прежний.
        if let here = workspace.floorPlans.first(where: { $0.id.uuidString == id }), let index = next.floorPlans.firstIndex(where: { $0.id == here.id }) {
            next.floorPlans[index] = next.floorPlans[index].joining(here, mine: here) { _ in true }
        }
        // Отметки — как у любой правки: у варианта дизайна и у многих полей (снимок, стена, срок) они свои, со старой вернулось бы чужое.
        next.recordChanges(from: workspace, plansChanged: slot.prefix == ProjectWorkspace.SyncKey.plan, at: now)
        return next
    }

    // MARK: Разновидности

    private static func suffix(_ key: String, _ slot: Slot) -> String? { key.hasPrefix(slot.prefix) ? String(key.dropFirst(slot.prefix.count)) : nil }
    private static func slot(of key: String) -> Slot? { slots.first { $0.prefix.hasSuffix(":") ? key.hasPrefix($0.prefix) : key == $0.prefix } }

    private static func encode<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(value)
    }

    /// Записи списком.
    private static func list<T: Codable>(_ prefix: String, _ path: WritableKeyPath<ProjectWorkspace, [T]>, _ id: @escaping (T) -> String, _ title: @escaping (T) -> String?) -> Slot {
        Slot(prefix: prefix, read: { workspace, key in workspace[keyPath: path].first { id($0) == key }.flatMap(encode) }, write: { workspace, key, data in
            let at = workspace[keyPath: path].firstIndex { id($0) == key }
            guard let value = data.flatMap({ try? JSONDecoder().decode(T.self, from: $0) }) else {
                if let at { workspace[keyPath: path].remove(at: at) }
                return
            }
            if let at { workspace[keyPath: path][at] = value } else { workspace[keyPath: path].insert(value, at: 0) }
        }, title: { workspace, key in workspace[keyPath: path].first { id($0) == key }.flatMap(title) })
    }

    /// Одно значение объекта.
    private static func field<T: Codable>(_ key: String, _ path: WritableKeyPath<ProjectWorkspace, T>, _ title: String) -> Slot {
        Slot(prefix: key, read: { workspace, _ in encode([workspace[keyPath: path]]) }, write: { workspace, _, data in
            if let value = data.flatMap({ try? JSONDecoder().decode([T].self, from: $0) })?.first { workspace[keyPath: path] = value }
        }, title: { _, _ in title.tr })
    }

    private static func quoted(_ kind: String, _ text: String) -> String? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : String(format: kind.tr, String(clean.prefix(80)))
    }

    private static let slots: [Slot] = [
        list(ProjectWorkspace.SyncKey.task, \.tasks, { $0.id.uuidString }, { quoted("задача «%@»", $0.title) }),
        list(ProjectWorkspace.SyncKey.plan, \.floorPlans, { $0.id.uuidString }, { quoted("комната «%@»", $0.name.tr) }),
        list(ProjectWorkspace.SyncKey.diary, \.diary, { $0.id.uuidString }, { quoted("запись «%@»", $0.text) }),
        list(WorksKey.work, \.sharedWorks.schedule, { $0.id.uuidString }, { quoted("работа «%@»", $0.titleWithPlace) }),
        list(WorksKey.remark, \.sharedWorks.remarks, { $0.id.uuidString }, { quoted("замечание «%@»", $0.title) }),
        list(WorksKey.report, \.sharedWorks.reports, { $0.id.uuidString }, { report in quoted("отчёт «%@»", report.summary.isEmpty ? report.author : report.summary) }),
        list(WorksKey.contract, \.sharedWorks.contracts, { $0.id.uuidString }, { _ in "договор".tr }),
        spends,
        field(ProjectWorkspace.SyncKey.budgetLimit, \.budgetLimit, "бюджет объекта"),
        field(ProjectWorkspace.SyncKey.payments, \.paymentPlan, "график платежей"),
        field(ProjectWorkspace.SyncKey.passport, \.sharedPassport, "паспорт объекта"),
        field(ProjectWorkspace.SyncKey.moveIn, \.passport.moveIn, "день переезда"),
    ]

    /// Траты — через книгу денег: сумма статьи меняется вместе с записью.
    private static let spends = Slot(prefix: SpendMerge.spendKey, read: { workspace, key in
        workspace.money?.spends.first { $0.id.uuidString == key }.flatMap(encode)
    }, write: { workspace, key, data in
        guard let id = UUID(uuidString: key) else { return }
        var ledger = workspace.ledger
        ledger.remove(id)
        if let record = data.flatMap({ try? JSONDecoder().decode(SpendRecord.self, from: $0) }) { _ = ledger.add(record) }
        workspace.budgetItems = ledger.items
        workspace.money = ledger.money
    }, title: { workspace, key in
        workspace.money?.spends.first { $0.id.uuidString == key }.flatMap { spend in
            let what = spend.what.isEmpty ? spend.payee : spend.what
            return String(format: "трата %@".tr, CalculationEngine.money(spend.amount)) + (what.isEmpty ? "" : ", " + what)
        }
    })

    /// У комнаты — что именно поменялось: «комната «Кухня»: стены, мебель».
    private static func words(_ key: String, _ title: String, _ before: ProjectWorkspace, _ after: ProjectWorkspace, _ id: String) -> String {
        guard key.hasPrefix(ProjectWorkspace.SyncKey.plan), let old = before.floorPlans.first(where: { $0.id.uuidString == id }), let new = after.floorPlans.first(where: { $0.id.uuidString == id }) else { return title }
        var parts: [String] = []
        if old.name != new.name { parts.append("название") }
        let a = old.chosenProposal, b = new.chosenProposal
        if new.proposals.count > old.proposals.count { parts.append("новый дизайн") } else if let a, let b {
            if a.walls != b.walls { parts.append("стены") }
            if a.floor != b.floor { parts.append("пол") }
            if a.ceiling != b.ceiling { parts.append("потолок") }
            if encode(a.furniture) != encode(b.furniture) { parts.append("мебель") }
        }
        if encode(old.segments) != encode(new.segments) || old.ceilingHeight != new.ceilingHeight { parts.append("размеры") }
        return parts.isEmpty ? title : title + ": " + parts.map(\.tr).joined(separator: ", ")
    }
}

extension ProjectWorkspace {
    /// «Работы» без Optional: пустые — как их нет.
    fileprivate var sharedWorks: ObjectWorks {
        get { works ?? ObjectWorks() }
        set { works = newValue }
    }

    /// Паспорт без домофона (он только на этом iPhone) и без полей со своими отметками: тип, этаж и день переезда могли поменять позже.
    fileprivate var sharedPassport: ObjectPassport {
        get { Self.mainPassport(passport) }
        set {
            var next = Self.withKind(of: passport, into: newValue)
            (next.moveIn, next.entry) = (passport.moveIn, passport.entry)
            passport = next
        }
    }

    fileprivate struct PaymentPlan: Codable { var stages: [PaymentStage]?; var sum: Double? }
    /// График платежей и сумма договора меняются вместе.
    fileprivate var paymentPlan: PaymentPlan {
        get { PaymentPlan(stages: paymentStages, sum: paymentContractSum) }
        set { (paymentStages, paymentContractSum) = (newValue.stages, newValue.sum) }
    }
}

#if canImport(UIKit)
import SwiftUI

/// Правки других людей, которые увидел этот iPhone: месяц, не больше шестидесяти на объект. Лежат файлом в кэше: пропадёт — пропадёт
/// только «Вернуть», сам объект цел.
@MainActor final class SharedChangesLog: ObservableObject {
    static let shared = SharedChangesLog()
    static let limit = 60, days = 31.0

    @Published private(set) var byObject: [UUID: [SharedChange]]
    private static var file: URL { UserDataPaths.caches.appendingPathComponent("SharedChanges.json") }

    private init() { byObject = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode([UUID: [SharedChange]].self, from: $0) } ?? [:] }

    func add(_ fresh: [SharedChange], object: UUID, now: Date = Date()) {
        guard !fresh.isEmpty else { return }
        // Ту же запись правили снова — прежняя строка остаётся в ленте, а вернуть можно только последнюю.
        let keys = Set(fresh.map(\.key))
        let old = (byObject[object] ?? []).map { change in
            var change = change
            if keys.contains(change.key) { change.undone = true; change.before = nil }
            return change
        }
        let kept = (fresh + old).filter { now.timeIntervalSince($0.at) < Self.days * 86_400 }
        byObject[object] = Array(kept.sorted { $0.at > $1.at }.prefix(Self.limit))
        save()
    }

    /// Вернуть, как было; false — запись с тех пор меняли.
    func revert(_ id: UUID, object: UUID, store: AppStore) -> Bool {
        guard let at = byObject[object]?.firstIndex(where: { $0.id == id }), let workspace = store.workspaceSnapshot(object), let next = byObject[object]?[at].reverted(in: workspace) else { return false }
        store.replaceWorkspace(next)
        byObject[object]?[at].undone = true
        byObject[object]?[at].before = nil
        save()
        Task { await ObjectSync.refresh(store, object: object, force: true) }
        return true
    }

    func forget(_ object: UUID) { byObject[object] = nil; save() }

    #if DEBUG
    func show(_ sample: [SharedChange], object: UUID) { byObject[object] = sample }
    #endif

    private func save() {
        guard !ScreenshotMode.active, let data = try? JSONEncoder().encode(byObject) else { return }
        try? data.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
#endif
