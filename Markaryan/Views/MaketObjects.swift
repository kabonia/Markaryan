import SwiftUI

// MARK: - Архив объектов

/// Архив объектов на этом iPhone: убранные объекты не мешают в списке, их можно вернуть или удалить. Удалённые месяц лежат тут же
/// (`trashed`, правила — Core/ObjectTrash.swift): их не видно нигде, кроме «Удалённого».
@MainActor final class MaketObjectArchive: ObservableObject {
    static let shared = MaketObjectArchive()
    private static let key = "maket.archivedObjects", trashKey = "maket.trashedObjects", marksKey = "maket.archiveMarks"

    /// Убранные с глаз: и архив, и удалённые.
    @Published private(set) var ids: Set<UUID>
    /// Удалённые: когда удалили.
    @Published private(set) var trashed: [UUID: Date]
    /// Когда убрали или вернули: по этому сходятся телефоны одного аккаунта.
    private var moments: [String: Int]

    private init() {
        let raw = UserDefaults.standard.stringArray(forKey: Self.key) ?? []
        ids = Set(raw.compactMap(UUID.init(uuidString:)))
        let gone = UserDefaults.standard.dictionary(forKey: Self.trashKey) as? [String: Date] ?? [:]
        trashed = Dictionary(gone.compactMap { key, date in UUID(uuidString: key).map { ($0, date) } }, uniquingKeysWith: { a, _ in a })
        moments = UserDefaults.standard.dictionary(forKey: Self.marksKey) as? [String: Int] ?? [:]
        // Убрали ещё до отметок: любая новая правка важнее.
        for id in ids where trashed[id] == nil && moments[id.uuidString] == nil { moments[id.uuidString] = 1 }
    }

    func contains(_ id: UUID) -> Bool { ids.contains(id) }

    func isTrashed(_ id: UUID) -> Bool { trashed[id] != nil }

    func archive(_ id: UUID) { note(id); ids.insert(id); save() }
    func trash(_ id: UUID, at date: Date = Date()) { trashed[id] = date; ids.insert(id); save() }
    /// Из архива и из «Удалённого» — обратно в список.
    func restore(_ id: UUID) {
        if !isTrashed(id) || moments[id.uuidString] != nil { note(id) }
        trashed[id] = nil
        ids.remove(id)
        save()
    }
    /// Объекта больше нет.
    func forget(_ id: UUID) { moments[id.uuidString] = nil; trashed[id] = nil; ids.remove(id); save() }

    /// Отметка для копии в аккаунте; nil — объект в архив не убирали.
    func mark(_ id: UUID) -> AccountObjects.Shelf? { moments[id.uuidString].map { AccountObjects.Shelf(on: ids.contains(id), at: $0) } }

    /// Отметка с другого телефона аккаунта: новее своей — принимаем.
    func learn(_ id: UUID, _ other: AccountObjects.Shelf?) {
        guard let other, !isTrashed(id), other.beats(mark(id)) else { return }
        moments[id.uuidString] = other.at
        if other.on { ids.insert(id) } else { ids.remove(id) }
        save()
    }

    private func note(_ id: UUID) { moments[id.uuidString] = Int(Date().timeIntervalSince1970) }

    private func save() {
        UserDefaults.standard.set(moments, forKey: Self.marksKey)
        UserDefaults.standard.set(ids.map(\.uuidString).sorted(), forKey: Self.key)
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: trashed.map { ($0.key.uuidString, $0.value) }), forKey: Self.trashKey)
    }
}

extension AppStore {
    /// Объектов в архиве: удалённые и открытый сейчас — не в счёт.
    @MainActor var archivedCount: Int {
        let archive = MaketObjectArchive.shared
        return objects.filter { archive.contains($0.id) && !archive.isTrashed($0.id) && $0.id != activeProjectID }.count
    }
}

/// Шаг «Моих объектов»: убранные объекты большими карточками. «Вернуть» на виду, «Удалить» — в «Ещё».
struct MaketObjectArchiveView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var archive = MaketObjectArchive.shared
    @State private var deleting: ProjectWorkspace?

    private var archived: [ProjectWorkspace] { store.objects.filter { archive.contains($0.id) && !archive.isTrashed($0.id) } }

    var body: some View {
        let archived = self.archived
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if archived.isEmpty {
                    MaketEmptyState(clip: "archive", title: "В архиве пусто",
                                    text: "Закончили ремонт — уберите объект сюда: он не мешает в списке, и ничего не удаляется.")
                } else {
                    ForEach(archived) { card($0) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Ничего не пропадает").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text("Чеки, гарантии и фото проводов под рукой").captionStyle()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16).softCard()
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .pageTitle("Архив")
        .helperScreen("Архив")
        .deleteProjectSheet(item: $deleting)
        .onChange(of: store.objects.count) { _, _ in
            // Удалённый объект больше не числится в архиве.
            for id in archive.ids where !store.objects.contains(where: { $0.id == id }) { archive.forget(id) }
        }
    }

    private func card(_ object: ProjectWorkspace) -> some View {
        ObjectCard(object: object, full: false)
            .overlay(alignment: .topLeading) {
                Button { Haptics.tap(); restore(object) } label: {
                    Text("Вернуть").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 18).frame(minHeight: 44).background(Theme.sceneAccent, in: Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .padding(12)
            }
            .overlay(alignment: .topTrailing) {
                Menu {
                    Button(role: .destructive) { deleting = object } label: { Label("Удалить", systemImage: "trash") }
                } label: { ObjectCardMore() }
                    .accessibilityLabel(Text(verbatim: "Ещё".tr + ": " + object.displayName))
            }
    }

    private func restore(_ object: ProjectWorkspace) {
        withAnimation(.snappy) { archive.restore(object.id) }
        UndoCenter.shared.saved(String(format: "«%@» снова в списке".tr, object.displayName))
    }
}
