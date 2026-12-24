import SwiftUI

// MARK: - Поиск по своему — для экрана поиска
// Что и как находится — RecordSearch.swift (под тестами). Здесь записи берутся из приложения, а слова разбираются и
// сверяются не на главном потоке: набирать можно, не дожидаясь.
// Экран: `@StateObject private var finder = RecordFinder()`; `.task { finder.load(store) }` — открыли поиск или вернулись в
// него; `.onChange(of: query) { _, text in finder.search(text) }`; строки — `finder.found.sections`. Запись другого объекта —
// сначала `store.selectProject(record.object)`, потом `open(record.open)`.

@MainActor final class RecordFinder: ObservableObject {
    @Published private(set) var found = RecordSearch.Found()
    /// По какому запросу найдено: пока считается новый, прежнее не мигает.
    @Published private(set) var asked = ""
    private var index: Task<HouseBuildBox<RecordSearch>, Never>?
    private var job: Task<Void, Never>?

    /// Взять записи такими, как сейчас.
    func load(_ store: AppStore) {
        let sources = Sources(store)
        index = Task.detached(priority: .userInitiated) { HouseBuildBox(value: sources.index()) }
        if !asked.isEmpty { search(asked) }
    }

    func search(_ text: String) {
        job?.cancel()
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        asked = clean
        guard !clean.isEmpty, let index else { found = RecordSearch.Found(); return }
        job = Task {
            let search = await index.value
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: search.value.find(clean)) }.value
            guard !Task.isCancelled else { return }
            found = result.value
        }
    }
}

/// Копии записей на эту минуту: дальше с ними работает фоновая задача, а не экран.
private struct Sources: @unchecked Sendable {
    let language = AppLanguage.code
    var places: [RecordSearch.Place] = []
    var records: [(record: FoundRecord, also: [String])] = []
    var known: Set<UUID> = []

    @MainActor init(_ store: AppStore) {
        let open = store.activeProjectID ?? AppStore.looseWorkID, archive = MaketObjectArchive.shared, links = ObjectLinks.shared
        let live = store.workspaceSnapshot(open)
        for workspace in store.projectWorkspaces where !archive.isTrashed(workspace.id) {
            let isOpen = workspace.id == open, isLoose = workspace.id == AppStore.looseWorkID
            places.append(RecordSearch.Place(workspace: isOpen ? live ?? workspace : workspace, name: isLoose ? "Без объекта".tr : workspace.displayName,
                                             isOpen: isOpen, inArchive: archive.contains(workspace.id)))
        }
        // Книга «Мои мастера и магазины»: сразу позвонить.
        for contact in ContactsBook.shared.contacts {
            known.insert(contact.id)
            records.append((FoundRecord(id: "contact-" + contact.id.uuidString, kind: .person, title: contact.name, detail: contact.subtitle, open: .contact(contact.id),
                                        phone: contact.phone, date: contact.lastContactAt), [contact.company ?? "", contact.note ?? ""]))
        }
        func owner(_ kind: ObjectLinks.Kind, _ id: String) -> (id: UUID?, name: String?) {
            guard let object = links.object(of: kind, id: id) else { return (nil, nil) }
            return (object, object == open ? nil : store.objectName(object))
        }
        for estimate in DocEstimateCenter.shared.saved {
            let home = owner(.docEstimate, estimate.id)
            records.append((FoundRecord(id: "estimate-" + estimate.id, kind: .estimate, title: estimate.title, detail: estimate.city + " · " + CalculationEngine.money(estimate.total),
                                        open: .savedEstimate(estimate.id), object: home.id, objectName: home.name, date: estimate.date), []))
        }
        for item in store.calculations {
            let home = owner(.calculation, item.id.uuidString)
            let result = item.result.lines.first.map { $0.label.tr + ": " + $0.formatted } ?? ""
            records.append((FoundRecord(id: "calculation-" + item.id.uuidString, kind: .calculation, title: item.kind.title.tr, detail: result, open: .calculation(item.id),
                                        object: home.id, objectName: home.name, date: item.date), [item.object]))
        }
        for tender in TenderCenter.shared.tenders {
            let object = TenderCenter.shared.object(of: tender)
            records.append((FoundRecord(id: "request-" + tender.id, kind: .request, title: tender.title, detail: String(format: "предложений: %lld".tr, tender.bids.count),
                                        open: .priceRequest(tender.id), object: object, objectName: object == open ? nil : store.objectName(object)),
                            tender.bids.map(\.name) + tender.lines.map(\.name)))
        }
    }

    /// Список закупки лежит файлом — читаем здесь же, в фоне.
    func index() -> RecordSearch {
        var search = RecordSearch(language: language, translate: { $0.tr })
        for item in records { search.add(item.record, also: item.also) }
        let lists = ShoppingListStore()
        for var place in places {
            place.purchases = lists.load(place.workspace.id.uuidString)
            search.add(place, known: known)
        }
        return search
    }
}
