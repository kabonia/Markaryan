import SwiftUI

// MARK: - Архив объектов

/// Архив объектов на этом iPhone: убранные объекты не мешают в списке, их можно вернуть или удалить. Удалённые месяц лежат тут же
/// (`trashed`, правила — Core/ObjectTrash.swift): их не видно нигде, кроме «Удалённого».
@MainActor final class MaketObjectArchive: ObservableObject {
    static let shared = MaketObjectArchive()
    private static let key = "maket.archivedObjects", trashKey = "maket.trashedObjects"

    /// Убранные с глаз: и архив, и удалённые.
    @Published private(set) var ids: Set<UUID>
    /// Удалённые: когда удалили.
    @Published private(set) var trashed: [UUID: Date]

    private init() {
        let raw = UserDefaults.standard.stringArray(forKey: Self.key) ?? []
        ids = Set(raw.compactMap(UUID.init(uuidString:)))
        let gone = UserDefaults.standard.dictionary(forKey: Self.trashKey) as? [String: Date] ?? [:]
        trashed = Dictionary(gone.compactMap { key, date in UUID(uuidString: key).map { ($0, date) } }, uniquingKeysWith: { a, _ in a })
    }

    func contains(_ id: UUID) -> Bool { ids.contains(id) }

    func isTrashed(_ id: UUID) -> Bool { trashed[id] != nil }

    func archive(_ id: UUID) { ids.insert(id); save() }
    func trash(_ id: UUID, at date: Date = Date()) { trashed[id] = date; ids.insert(id); save() }
    /// Из архива и из «Удалённого» — обратно в список.
    func restore(_ id: UUID) { trashed[id] = nil; ids.remove(id); save() }

    private func save() {
        UserDefaults.standard.set(ids.map(\.uuidString).sorted(), forKey: Self.key)
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: trashed.map { ($0.key.uuidString, $0.value) }), forKey: Self.trashKey)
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
        .navigationTitle("Архив")
        .pageTitleMode()
        .helperScreen("Архив")
        .deleteProjectSheet(item: $deleting)
        .onChange(of: store.objects.count) { _, _ in
            // Удалённый объект больше не числится в архиве.
            for id in archive.ids where !store.objects.contains(where: { $0.id == id }) { archive.restore(id) }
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
